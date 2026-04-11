/// main.rs — claude-meter 阶段2入口
///
/// 阶段2新增：axum HTTP API on 127.0.0.1:7421
///   GET /health  /stats/now  /stats/recent  /stats/daily  /stats/session/:id

mod alerts;
mod attribution;
mod autocompact; // Phase 01-02: CTX auto-compact monitoring loop
mod compact;     // Phase 01-02: compact trigger (stub → full in 01-03)
mod db;
mod parser;
mod predictor;
mod pricing;
mod watcher;
mod api; // Phase 2 填充

use anyhow::Result;
use std::sync::{Arc, Mutex};
use tokio::sync::mpsc;
#[tokio::main]
async fn main() -> Result<()> {
    // 初始化日志（RUST_LOG=info 或 debug）
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::from_default_env()
                .add_directive("claude_meter=info".parse()?),
        )
        .init();

    println!("╔══════════════════════════════════════════╗");
    println!("║   claude-meter v0.1.0  (Phase 2)        ║");
    println!("║   monitoring ~/.claude/projects/         ║");
    println!("║   HTTP API  →  http://127.0.0.1:7421    ║");
    println!("╚══════════════════════════════════════════╝");

    let started_at = std::time::Instant::now();

    // 打开 SQLite
    let conn = db::open_db()?;
    let conn = Arc::new(Mutex::new(conn));

    // channel：watcher → main，传递新 turn 事件
    let (tx, mut rx) = mpsc::channel::<parser::RawTurn>(64);

    // 启动文件监听（全量扫描 + notify）
    watcher::start(Arc::clone(&conn), tx).await?;

    // 打印启动后的当前状态
    {
        let c = conn.lock().unwrap();
        let (today_cost, today_turns) = db::get_today_stats(&c)?;
        let recent = db::get_recent_turns(&c, 1)?;

        println!("\n─── 启动快照 ───────────────────────────────");
        println!("  今日: ${:.4}  ({} turns)", today_cost, today_turns);

        if let Some(last) = recent.first() {
            let model_short = model_short(&last.model);
            println!(
                "  最近一轮: ${:.4} @ {}  [{} in / {} out / {} cache_read / {} cache_create]",
                last.cost_usd,
                model_short,
                last.input_tokens,
                last.output_tokens,
                last.cache_read_tokens,
                last.cache_creation_tokens,
            );
            if let Some(tag) = &last.attribution_tag {
                println!("  归因: {}", tag);
            }
        } else {
            println!("  (暂无历史数据)");
        }
        println!("────────────────────────────────────────────");
    }

    // 启动 HTTP API 服务器
    {
        let api_conn = Arc::clone(&conn);
        tokio::spawn(async move {
            let app = api::router(api_conn, started_at);
            let listener = tokio::net::TcpListener::bind("127.0.0.1:7421")
                .await
                .expect("bind 127.0.0.1:7421 失败，端口是否被占用？");
            tracing::info!("HTTP API listening on http://127.0.0.1:7421");
            axum::serve(listener, app).await.expect("axum serve error");
        });
    }

    // 启动 CTX auto-compact 监控循环 (Plan 01-02, D-13)
    {
        let autocompact_conn = Arc::clone(&conn);
        tokio::spawn(autocompact::run_autocompact_loop(autocompact_conn));
    }

    println!("\n[monitoring] 等待新 turn... (Ctrl-C 退出)\n");

    // 告警引擎（实时模式，有副作用通知）
    let mut alert_engine = alerts::AlertEngine::new();

    // 主循环：处理 watcher 推送的新 turn
    while let Some(turn) = rx.recv().await {
        let cost = pricing::calculate_cost(
            &turn.model,
            turn.input_tokens,
            turn.output_tokens,
            turn.cache_read_tokens,
            turn.cache_creation_tokens,
        );
        let model_short = model_short(&turn.model);
        let ts_ms = turn.timestamp.timestamp_millis();

        // 今日累计
        let (today_cost, today_turns) = {
            let c = conn.lock().unwrap();
            db::get_today_stats(&c).unwrap_or((0.0, 0))
        };

        println!(
            "monitoring... last turn: ${:.4} @ {}  │  today: ${:.4} ({} turns)  │  session: {}",
            cost,
            model_short,
            today_cost,
            today_turns,
            &turn.session_id[..8.min(turn.session_id.len())],
        );

        // 打印 token 细节
        println!(
            "             in={} out={} cache_read={} cache_create={}",
            turn.input_tokens,
            turn.output_tokens,
            turn.cache_read_tokens,
            turn.cache_creation_tokens,
        );

        // 告警检测（dry_run=false，会真发通知）
        let alert_events = alert_engine.process_turn(
            &turn.session_id,
            &turn.model,
            cost,
            ts_ms,
            false,
        );
        for ev in &alert_events {
            tracing::warn!("ALERT [{}] session={} detail={}", ev.rule, ev.session_id, ev.detail);
            // 持久化到 alert_events 表
            let rule_str = ev.rule.to_string();
            let c = conn.lock().unwrap();
            if let Err(e) = db::insert_alert_event(&c, &rule_str, &ev.session_id, &ev.detail, ev.timestamp_ms) {
                tracing::error!("failed to persist alert: {e}");
            }
        }
    }

    Ok(())
}

/// 把 "claude-sonnet-4-6" 缩短为 "sonnet"
fn model_short(model: &str) -> &str {
    if model.contains("opus") {
        "opus"
    } else if model.contains("haiku") {
        "haiku"
    } else if model.contains("sonnet") {
        "sonnet"
    } else {
        model
    }
}
