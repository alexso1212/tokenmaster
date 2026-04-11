/// db.rs — SQLite 数据层
///
/// 数据库路径: ~/.claude-meter/data.db
/// 三张表：turns / sessions / daily

use anyhow::{Context, Result};
use chrono::Utc;
use rusqlite::{params, Connection};
use std::path::PathBuf;

use crate::parser::RawTurn;
use crate::pricing::calculate_cost;

/// 打开（或创建）数据库，执行建表
pub fn open_db() -> Result<Connection> {
    let dir = db_dir()?;
    std::fs::create_dir_all(&dir)
        .with_context(|| format!("create dir {:?}", dir))?;

    let path = dir.join("data.db");
    let conn = Connection::open(&path)
        .with_context(|| format!("open sqlite {:?}", path))?;

    // WAL 模式：读写并发更好
    conn.execute_batch("PRAGMA journal_mode=WAL;")?;

    create_tables(&conn)?;
    Ok(conn)
}

fn db_dir() -> Result<PathBuf> {
    let home = std::env::var("HOME").context("HOME not set")?;
    Ok(PathBuf::from(home).join(".claude-meter"))
}

fn create_tables(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        r#"
        CREATE TABLE IF NOT EXISTS turns (
            id                  INTEGER PRIMARY KEY AUTOINCREMENT,
            uuid                TEXT    NOT NULL DEFAULT '',
            session_id          TEXT    NOT NULL,
            project_path        TEXT    NOT NULL,
            timestamp           INTEGER NOT NULL,   -- unix ms
            model               TEXT    NOT NULL,
            input_tokens        INTEGER NOT NULL DEFAULT 0,
            output_tokens       INTEGER NOT NULL DEFAULT 0,
            cache_read_tokens   INTEGER NOT NULL DEFAULT 0,
            cache_creation_tokens INTEGER NOT NULL DEFAULT 0,
            cost_usd            REAL    NOT NULL DEFAULT 0,
            attribution_tag     TEXT,
            attribution_detail  TEXT
        );

        -- uuid 去重：同一 turn 即使写多次 timestamp 不同也只保留一条
        CREATE UNIQUE INDEX IF NOT EXISTS idx_turns_dedup
            ON turns (uuid);

        CREATE INDEX IF NOT EXISTS idx_turns_ts
            ON turns (timestamp);

        CREATE TABLE IF NOT EXISTS sessions (
            session_id      TEXT    PRIMARY KEY,
            project_path    TEXT    NOT NULL,
            started_at      INTEGER NOT NULL,
            last_turn_at    INTEGER NOT NULL,
            turn_count      INTEGER NOT NULL DEFAULT 0,
            total_cost_usd  REAL    NOT NULL DEFAULT 0,
            total_input     INTEGER NOT NULL DEFAULT 0,
            total_output    INTEGER NOT NULL DEFAULT 0
        );

        CREATE TABLE IF NOT EXISTS daily (
            date            TEXT    PRIMARY KEY,   -- YYYY-MM-DD
            total_cost_usd  REAL    NOT NULL DEFAULT 0,
            turn_count      INTEGER NOT NULL DEFAULT 0,
            session_count   INTEGER NOT NULL DEFAULT 0
        );

        -- 记录每个文件读到哪个 offset，用于增量扫描
        CREATE TABLE IF NOT EXISTS file_offsets (
            path    TEXT    PRIMARY KEY,
            offset  INTEGER NOT NULL DEFAULT 0
        );

        -- 告警历史
        CREATE TABLE IF NOT EXISTS alert_events (
            id              INTEGER PRIMARY KEY AUTOINCREMENT,
            rule            TEXT    NOT NULL,   -- SUBAGENT_BURST | HOURLY_BUDGET
            session_id      TEXT    NOT NULL,
            detail          TEXT    NOT NULL,
            triggered_at    INTEGER NOT NULL,   -- unix ms
            seen            INTEGER NOT NULL DEFAULT 0  -- 0=unseen, 1=seen
        );

        CREATE INDEX IF NOT EXISTS idx_alerts_ts
            ON alert_events (triggered_at);
        "#,
    )?;
    Ok(())
}

/// 插入一个 turn（忽略重复）
/// 同时 upsert sessions 和 daily 聚合
pub fn insert_turn(conn: &Connection, turn: &RawTurn) -> Result<bool> {
    let ts_ms = turn.timestamp.timestamp_millis();
    let cost = calculate_cost(
        &turn.model,
        turn.input_tokens,
        turn.output_tokens,
        turn.cache_read_tokens,
        turn.cache_creation_tokens,
    );

    // INSERT OR IGNORE — uuid 唯一索引去重，同一 turn 多次写入只保留首条
    let inserted = conn.execute(
        r#"INSERT OR IGNORE INTO turns
           (uuid, session_id, project_path, timestamp, model,
            input_tokens, output_tokens, cache_read_tokens,
            cache_creation_tokens, cost_usd)
           VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)"#,
        params![
            turn.uuid,
            turn.session_id,
            turn.project_path,
            ts_ms,
            turn.model,
            turn.input_tokens,
            turn.output_tokens,
            turn.cache_read_tokens,
            turn.cache_creation_tokens,
            cost,
        ],
    )?;

    if inserted == 0 {
        return Ok(false); // 重复，跳过
    }

    // Upsert sessions
    conn.execute(
        r#"INSERT INTO sessions
               (session_id, project_path, started_at, last_turn_at,
                turn_count, total_cost_usd, total_input, total_output)
           VALUES (?1, ?2, ?3, ?3, 1, ?4, ?5, ?6)
           ON CONFLICT(session_id) DO UPDATE SET
               last_turn_at    = MAX(last_turn_at, excluded.last_turn_at),
               turn_count      = turn_count + 1,
               total_cost_usd  = total_cost_usd + excluded.total_cost_usd,
               total_input     = total_input + excluded.total_input,
               total_output    = total_output + excluded.total_output"#,
        params![
            turn.session_id,
            turn.project_path,
            ts_ms,
            cost,
            turn.input_tokens,
            turn.output_tokens,
        ],
    )?;

    // Upsert daily
    let date_str = turn.timestamp.format("%Y-%m-%d").to_string();
    conn.execute(
        r#"INSERT INTO daily (date, total_cost_usd, turn_count, session_count)
           VALUES (?1, ?2, 1, 1)
           ON CONFLICT(date) DO UPDATE SET
               total_cost_usd  = total_cost_usd + excluded.total_cost_usd,
               turn_count      = turn_count + 1"#,
        params![date_str, cost],
    )?;

    Ok(true)
}

/// 读取某文件的已知 offset
pub fn get_file_offset(conn: &Connection, path: &str) -> Result<u64> {
    let offset: Option<i64> = conn
        .query_row(
            "SELECT offset FROM file_offsets WHERE path = ?1",
            params![path],
            |row| row.get(0),
        )
        .ok();
    Ok(offset.unwrap_or(0) as u64)
}

/// 保存某文件的 offset
pub fn set_file_offset(conn: &Connection, path: &str, offset: u64) -> Result<()> {
    conn.execute(
        "INSERT OR REPLACE INTO file_offsets (path, offset) VALUES (?1, ?2)",
        params![path, offset as i64],
    )?;
    Ok(())
}

/// 查最近 N 轮（用于打印 last turn）
pub fn get_recent_turns(conn: &Connection, n: usize) -> Result<Vec<TurnRow>> {
    let mut stmt = conn.prepare(
        r#"SELECT session_id, project_path, timestamp, model,
                  input_tokens, output_tokens, cache_read_tokens,
                  cache_creation_tokens, cost_usd, attribution_tag
           FROM turns
           ORDER BY timestamp DESC
           LIMIT ?1"#,
    )?;
    let rows = stmt.query_map(params![n as i64], |row| {
        Ok(TurnRow {
            session_id: row.get(0)?,
            project_path: row.get(1)?,
            timestamp_ms: row.get(2)?,
            model: row.get(3)?,
            input_tokens: row.get(4)?,
            output_tokens: row.get(5)?,
            cache_read_tokens: row.get(6)?,
            cache_creation_tokens: row.get(7)?,
            cost_usd: row.get(8)?,
            attribution_tag: row.get(9)?,
        })
    })?;

    let mut result = Vec::new();
    for r in rows {
        result.push(r?);
    }
    Ok(result)
}

/// turns 表的查询结果行
#[derive(Debug, Clone)]
pub struct TurnRow {
    pub session_id: String,
    pub project_path: String,
    pub timestamp_ms: i64,
    pub model: String,
    pub input_tokens: i64,
    pub output_tokens: i64,
    pub cache_read_tokens: i64,
    pub cache_creation_tokens: i64,
    pub cost_usd: f64,
    pub attribution_tag: Option<String>,
}

/// 今日统计（快速查询）
pub fn get_today_stats(conn: &Connection) -> Result<(f64, i64)> {
    let today = Utc::now().format("%Y-%m-%d").to_string();
    let row: Option<(f64, i64)> = conn
        .query_row(
            "SELECT total_cost_usd, turn_count FROM daily WHERE date = ?1",
            params![today],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .ok();
    Ok(row.unwrap_or((0.0, 0)))
}

/// daily 表行
#[derive(Debug, Clone)]
pub struct DailyRow {
    pub date: String,
    pub total_cost_usd: f64,
    pub turn_count: i64,
    pub session_count: i64,
}

/// 查最近 N 天的 daily 聚合
pub fn get_daily_stats(conn: &Connection, days: i64) -> Result<Vec<DailyRow>> {
    let mut stmt = conn.prepare(
        r#"SELECT date, total_cost_usd, turn_count, session_count
           FROM daily
           ORDER BY date DESC
           LIMIT ?1"#,
    )?;
    let rows = stmt.query_map(params![days], |row| {
        Ok(DailyRow {
            date: row.get(0)?,
            total_cost_usd: row.get(1)?,
            turn_count: row.get(2)?,
            session_count: row.get(3)?,
        })
    })?;

    let mut result = Vec::new();
    for r in rows {
        result.push(r?);
    }
    Ok(result)
}

/// sessions 表行
#[derive(Debug, Clone)]
pub struct SessionRow {
    pub session_id: String,
    pub project_path: String,
    pub started_at: i64,
    pub last_turn_at: i64,
    pub turn_count: i64,
    pub total_cost_usd: f64,
    pub total_input: i64,
    pub total_output: i64,
}

/// 写入一条告警记录
pub fn insert_alert_event(
    conn: &Connection,
    rule: &str,
    session_id: &str,
    detail: &str,
    triggered_at: i64,
) -> Result<()> {
    conn.execute(
        r#"INSERT INTO alert_events (rule, session_id, detail, triggered_at, seen)
           VALUES (?1, ?2, ?3, ?4, 0)"#,
        params![rule, session_id, detail, triggered_at],
    )?;
    Ok(())
}

/// 查所有未读告警（seen=0），按时间倒序
pub fn get_unread_alerts(conn: &Connection) -> Result<Vec<AlertRow>> {
    let mut stmt = conn.prepare(
        r#"SELECT id, rule, session_id, detail, triggered_at, seen
           FROM alert_events
           WHERE seen = 0
           ORDER BY triggered_at DESC"#,
    )?;
    let rows = stmt.query_map([], |row| {
        Ok(AlertRow {
            id: row.get(0)?,
            rule: row.get(1)?,
            session_id: row.get(2)?,
            detail: row.get(3)?,
            triggered_at: row.get(4)?,
            seen: row.get::<_, i32>(5)? != 0,
        })
    })?;
    let mut result = Vec::new();
    for r in rows {
        result.push(r?);
    }
    Ok(result)
}

/// 把指定 id 列表标为已读；返回实际更新行数
pub fn mark_alerts_seen(conn: &Connection, ids: &[i64]) -> Result<usize> {
    if ids.is_empty() {
        return Ok(0);
    }
    let placeholders: String = (1..=ids.len())
        .map(|i| format!("?{i}"))
        .collect::<Vec<_>>()
        .join(", ");
    let sql = format!("UPDATE alert_events SET seen = 1 WHERE id IN ({placeholders})");
    let count = conn.execute(&sql, rusqlite::params_from_iter(ids))?;
    Ok(count)
}

/// 把所有未读告警标为已读；返回实际更新行数
pub fn mark_all_alerts_seen(conn: &Connection) -> Result<usize> {
    let count = conn.execute("UPDATE alert_events SET seen = 1 WHERE seen = 0", [])?;
    Ok(count)
}

/// 最近 N 小时的告警汇总（用于 /alerts/summary）
pub struct WorstAlert {
    pub rule: String,
    pub detail: String,
    pub triggered_at: i64,
}

pub struct AlertSummary {
    pub total: i64,
    pub by_rule: std::collections::HashMap<String, i64>,
    pub worst: Option<WorstAlert>,
}

pub fn get_alert_summary(conn: &Connection, hours: i64) -> Result<AlertSummary> {
    let cutoff_ms: i64 = {
        let now = chrono::Utc::now().timestamp_millis();
        now - hours * 3_600_000
    };
    let total: i64 = conn
        .query_row(
            "SELECT COUNT(*) FROM alert_events WHERE triggered_at >= ?1",
            params![cutoff_ms],
            |row| row.get(0),
        )
        .unwrap_or(0);

    let mut by_rule = std::collections::HashMap::new();
    {
        let mut stmt = conn.prepare(
            "SELECT rule, COUNT(*) FROM alert_events WHERE triggered_at >= ?1 GROUP BY rule",
        )?;
        let rows = stmt.query_map(params![cutoff_ms], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, i64>(1)?))
        })?;
        for r in rows {
            let (rule, count) = r?;
            by_rule.insert(rule, count);
        }
    }

    let worst: Option<WorstAlert> = conn
        .query_row(
            "SELECT rule, detail, triggered_at FROM alert_events WHERE triggered_at >= ?1 ORDER BY triggered_at DESC LIMIT 1",
            params![cutoff_ms],
            |row| Ok(WorstAlert {
                rule: row.get(0)?,
                detail: row.get(1)?,
                triggered_at: row.get(2)?,
            }),
        )
        .ok();

    Ok(AlertSummary { total, by_rule, worst })
}

/// 查最近 N 条告警（用于报表 / API）
pub fn get_recent_alerts(conn: &Connection, n: usize) -> Result<Vec<AlertRow>> {
    let mut stmt = conn.prepare(
        r#"SELECT id, rule, session_id, detail, triggered_at, seen
           FROM alert_events
           ORDER BY triggered_at DESC
           LIMIT ?1"#,
    )?;
    let rows = stmt.query_map(params![n as i64], |row| {
        Ok(AlertRow {
            id: row.get(0)?,
            rule: row.get(1)?,
            session_id: row.get(2)?,
            detail: row.get(3)?,
            triggered_at: row.get(4)?,
            seen: row.get::<_, i32>(5)? != 0,
        })
    })?;
    let mut result = Vec::new();
    for r in rows {
        result.push(r?);
    }
    Ok(result)
}

/// alert_events 表行
#[derive(Debug, Clone)]
pub struct AlertRow {
    pub id: i64,
    pub rule: String,
    pub session_id: String,
    pub detail: String,
    pub triggered_at: i64,
    pub seen: bool,
}

/// 按 session_id 查单条 session 记录
pub fn get_session_stats(conn: &Connection, session_id: &str) -> Result<Option<SessionRow>> {
    let row = conn
        .query_row(
            r#"SELECT session_id, project_path, started_at, last_turn_at,
                      turn_count, total_cost_usd, total_input, total_output
               FROM sessions WHERE session_id = ?1"#,
            params![session_id],
            |row| {
                Ok(SessionRow {
                    session_id: row.get(0)?,
                    project_path: row.get(1)?,
                    started_at: row.get(2)?,
                    last_turn_at: row.get(3)?,
                    turn_count: row.get(4)?,
                    total_cost_usd: row.get(5)?,
                    total_input: row.get(6)?,
                    total_output: row.get(7)?,
                })
            },
        )
        .ok();
    Ok(row)
}

/// Get ctx% for a session: latest turn's input_tokens / 200_000 * 100
/// Returns None if session has no turns (not found)
pub fn get_session_ctx(conn: &Connection, session_id: &str) -> Result<Option<f64>> {
    // Query the most recent turn for this session
    let input_tokens: Option<i64> = conn
        .query_row(
            r#"SELECT input_tokens
               FROM turns
               WHERE session_id = ?1
               ORDER BY timestamp DESC
               LIMIT 1"#,
            params![session_id],
            |row| row.get(0),
        )
        .ok();

    // Return None if no turns found, otherwise calculate ctx%
    Ok(input_tokens.map(|tokens| tokens as f64 / 200_000.0 * 100.0))
}
