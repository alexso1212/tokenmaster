/// api.rs — HTTP 路由（Phase 2）
///
/// 端点：
///   GET /health
///   GET /stats/now
///   GET /stats/recent?n=10
///   GET /stats/daily?days=7
///   GET /stats/session/:id

use axum::{
    extract::{Path, Query, State},
    routing::{get, post},
    Json, Router,
};
use rusqlite::Connection;
use serde::{Deserialize, Serialize};
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tower_http::cors::CorsLayer;

use crate::db;
use crate::predictor;

pub type DbConn = Arc<Mutex<Connection>>;

#[derive(Clone)]
pub struct AppState {
    pub conn: DbConn,
    pub started_at: Instant,
}

/// 构建 axum Router，挂载所有 /health + /stats/* 端点
pub fn router(conn: DbConn, started_at: Instant) -> Router {
    let state = AppState { conn, started_at };
    Router::new()
        .route("/health", get(health))
        .route("/stats/now", get(stats_now))
        .route("/stats/recent", get(stats_recent))
        .route("/stats/daily", get(stats_daily))
        .route("/stats/session/:id", get(stats_session))
        .route("/sessions/:id/ctx", get(sessions_ctx))
        .route("/alerts/unread", get(alerts_unread))
        .route("/alerts/mark_seen", post(alerts_mark_seen))
        .route("/alerts/summary", get(alerts_summary))
        .layer(CorsLayer::permissive())
        .with_state(state)
}

// ─── /health ────────────────────────────────────────────────────────────────

#[derive(Serialize)]
struct HealthResp {
    status: &'static str,
    uptime_s: u64,
}

async fn health(State(s): State<AppState>) -> Json<HealthResp> {
    Json(HealthResp {
        status: "ok",
        uptime_s: s.started_at.elapsed().as_secs(),
    })
}

// ─── /stats/now ─────────────────────────────────────────────────────────────

#[derive(Serialize)]
struct NowResp {
    today_cost_usd: f64,
    today_turns: i64,
    window: WindowResp,
    last_turn: Option<TurnSummary>,
}

#[derive(Serialize)]
struct WindowResp {
    cost_used: f64,
    minutes_elapsed: f64,
    minutes_remaining_estimate: f64,
    percent_used: f64,
}

#[derive(Serialize)]
struct TurnSummary {
    session_id: String,
    model: String,
    cost_usd: f64,
    input_tokens: i64,
    output_tokens: i64,
    cache_read_tokens: i64,
    timestamp_ms: i64,
}

async fn stats_now(State(s): State<AppState>) -> Json<NowResp> {
    let conn = s.conn.lock().unwrap();
    let (today_cost, today_turns) = db::get_today_stats(&conn).unwrap_or((0.0, 0));
    let recent = db::get_recent_turns(&conn, 1).unwrap_or_default();
    let w = predictor::predict_window(&conn).unwrap_or(predictor::WindowStats {
        cost_used: 0.0,
        minutes_elapsed: 0.0,
        minutes_remaining_estimate: 300.0,
        percent_used: 0.0,
    });

    let last_turn = recent.first().map(|t| TurnSummary {
        session_id: t.session_id.clone(),
        model: t.model.clone(),
        cost_usd: t.cost_usd,
        input_tokens: t.input_tokens,
        output_tokens: t.output_tokens,
        cache_read_tokens: t.cache_read_tokens,
        timestamp_ms: t.timestamp_ms,
    });

    Json(NowResp {
        today_cost_usd: today_cost,
        today_turns,
        window: WindowResp {
            cost_used: w.cost_used,
            minutes_elapsed: w.minutes_elapsed,
            minutes_remaining_estimate: w.minutes_remaining_estimate,
            percent_used: w.percent_used,
        },
        last_turn,
    })
}

// ─── /stats/recent ──────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct RecentQuery {
    n: Option<usize>,
}

async fn stats_recent(
    State(s): State<AppState>,
    Query(q): Query<RecentQuery>,
) -> Json<Vec<TurnSummary>> {
    let n = q.n.unwrap_or(10).min(100);
    let conn = s.conn.lock().unwrap();
    let turns = db::get_recent_turns(&conn, n).unwrap_or_default();
    Json(
        turns
            .into_iter()
            .map(|t| TurnSummary {
                session_id: t.session_id,
                model: t.model,
                cost_usd: t.cost_usd,
                input_tokens: t.input_tokens,
                output_tokens: t.output_tokens,
                cache_read_tokens: t.cache_read_tokens,
                timestamp_ms: t.timestamp_ms,
            })
            .collect(),
    )
}

// ─── /stats/daily ───────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct DailyQuery {
    days: Option<i64>,
}

#[derive(Serialize)]
struct DailyResp {
    date: String,
    total_cost_usd: f64,
    turn_count: i64,
    session_count: i64,
}

async fn stats_daily(
    State(s): State<AppState>,
    Query(q): Query<DailyQuery>,
) -> Json<Vec<DailyResp>> {
    let days = q.days.unwrap_or(7).min(90);
    let conn = s.conn.lock().unwrap();
    let rows = db::get_daily_stats(&conn, days).unwrap_or_default();
    Json(
        rows.into_iter()
            .map(|r| DailyResp {
                date: r.date,
                total_cost_usd: r.total_cost_usd,
                turn_count: r.turn_count,
                session_count: r.session_count,
            })
            .collect(),
    )
}

// ─── /stats/session/:id ─────────────────────────────────────────────────────

#[derive(Serialize)]
struct SessionResp {
    session_id: String,
    project_path: String,
    started_at_ms: i64,
    last_turn_at_ms: i64,
    turn_count: i64,
    total_cost_usd: f64,
    total_input: i64,
    total_output: i64,
}

async fn stats_session(
    State(s): State<AppState>,
    Path(id): Path<String>,
) -> Json<Option<SessionResp>> {
    let conn = s.conn.lock().unwrap();
    let row = db::get_session_stats(&conn, &id).unwrap_or(None);
    Json(row.map(|r| SessionResp {
        session_id: r.session_id,
        project_path: r.project_path,
        started_at_ms: r.started_at,
        last_turn_at_ms: r.last_turn_at,
        turn_count: r.turn_count,
        total_cost_usd: r.total_cost_usd,
        total_input: r.total_input,
        total_output: r.total_output,
    }))
}

// ─── /sessions/:id/ctx ──────────────────────────────────────────────────────

#[derive(Serialize)]
struct CtxResp {
    session_id: String,
    ctx_pct: f64,
}

async fn sessions_ctx(
    State(s): State<AppState>,
    Path(id): Path<String>,
) -> Result<Json<CtxResp>, axum::http::StatusCode> {
    let conn = s.conn.lock().unwrap();
    match db::get_session_ctx(&conn, &id) {
        Ok(Some(ctx_pct)) => Ok(Json(CtxResp {
            session_id: id,
            ctx_pct,
        })),
        Ok(None) => Err(axum::http::StatusCode::NOT_FOUND),
        Err(_) => Err(axum::http::StatusCode::INTERNAL_SERVER_ERROR),
    }
}

// ─── /alerts/unread ───────────────────────────────────────────────────────────

#[derive(Serialize)]
struct AlertItem {
    id: i64,
    rule: String,
    session_id: String,
    detail: String,
    triggered_at_cst: String, // "YYYY-MM-DD HH:MM:SS"
    age_minutes: i64,
}

#[derive(Serialize)]
struct UnreadResp {
    count: usize,
    alerts: Vec<AlertItem>,
}

async fn alerts_unread(State(s): State<AppState>) -> Json<UnreadResp> {
    let conn = s.conn.lock().unwrap();
    let rows = db::get_unread_alerts(&conn).unwrap_or_default();
    let now_ms = chrono::Utc::now().timestamp_millis();
    let alerts: Vec<AlertItem> = rows
        .into_iter()
        .map(|r| AlertItem {
            id: r.id,
            rule: r.rule,
            session_id: r.session_id,
            detail: r.detail,
            triggered_at_cst: ms_to_cst(r.triggered_at),
            age_minutes: (now_ms - r.triggered_at).max(0) / 60_000,
        })
        .collect();
    let count = alerts.len();
    Json(UnreadResp { count, alerts })
}

// ─── /alerts/mark_seen ────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct MarkSeenReq {
    ids: Option<Vec<i64>>,
    all: Option<bool>,
}

#[derive(Serialize)]
struct MarkSeenResp {
    marked: usize,
}

async fn alerts_mark_seen(
    State(s): State<AppState>,
    Json(body): Json<MarkSeenReq>,
) -> Json<MarkSeenResp> {
    let conn = s.conn.lock().unwrap();
    let marked = if body.all.unwrap_or(false) {
        db::mark_all_alerts_seen(&conn).unwrap_or(0)
    } else if let Some(ids) = body.ids {
        db::mark_alerts_seen(&conn, &ids).unwrap_or(0)
    } else {
        0
    };
    Json(MarkSeenResp { marked })
}

// ─── /alerts/summary ─────────────────────────────────────────────────────────

#[derive(Deserialize)]
struct SummaryQuery {
    hours: Option<i64>,
}

#[derive(Serialize)]
struct WorstItem {
    rule: String,
    detail: String,
    triggered_at_cst: String,
}

#[derive(Serialize)]
struct SummaryResp {
    window_hours: i64,
    total: i64,
    by_rule: std::collections::HashMap<String, i64>,
    worst: Option<WorstItem>,
}

async fn alerts_summary(
    State(s): State<AppState>,
    Query(q): Query<SummaryQuery>,
) -> Json<SummaryResp> {
    let hours = q.hours.unwrap_or(24).clamp(1, 168);
    let conn = s.conn.lock().unwrap();
    let summary = db::get_alert_summary(&conn, hours).unwrap_or(db::AlertSummary {
        total: 0,
        by_rule: std::collections::HashMap::new(),
        worst: None,
    });
    Json(SummaryResp {
        window_hours: hours,
        total: summary.total,
        by_rule: summary.by_rule,
        worst: summary.worst.map(|w| WorstItem {
            rule: w.rule,
            detail: w.detail,
            triggered_at_cst: ms_to_cst(w.triggered_at),
        }),
    })
}

// ─── 辅助：unix ms → Asia/Shanghai 时间字符串 ─────────────────────────────────

fn ms_to_cst(ms: i64) -> String {
    use chrono::TimeZone;
    let local_ts_s = ms / 1000 + 8 * 3600;
    chrono::Utc
        .timestamp_opt(local_ts_s, 0)
        .single()
        .unwrap_or_default()
        .format("%Y-%m-%d %H:%M:%S")
        .to_string()
}
