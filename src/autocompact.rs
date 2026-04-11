//! autocompact.rs — CTX auto-compact monitoring loop (Plan 01-02)
//! Polls active cmux workspaces every 60s, detects ctx% thresholds, triggers compact.
//! D-13: runs inside claude-meter as tokio::spawn task

use std::path::PathBuf;
use std::process::Command;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use rusqlite::Connection;
use tokio::time;
use tracing::{error, info, warn};

use crate::db;

// ─── Thresholds (D-07) ────────────────────────────────────────────────────────
const CTX_WARN_THRESHOLD: f64 = 65.0;
const CTX_COMPACT_THRESHOLD: f64 = 80.0;
const CTX_FORCE_THRESHOLD: f64 = 92.0;

// ─── Poll interval (D-14) ─────────────────────────────────────────────────────
const POLL_INTERVAL_SECS: u64 = 60;

// ─── Spinner character (D-08) — ✳ U+2733 = idle ──────────────────────────────
const IDLE_SPINNER: char = '\u{2733}';

pub type DbConn = Arc<Mutex<Connection>>;

/// Entry point: spawned as tokio::spawn task in main.rs (D-13)
pub async fn run_autocompact_loop(conn: DbConn) {
    info!(
        "autocompact: monitoring loop started (poll={}s, thresholds={}%/{}%/{}%)",
        POLL_INTERVAL_SECS, CTX_WARN_THRESHOLD, CTX_COMPACT_THRESHOLD, CTX_FORCE_THRESHOLD
    );

    let mut interval = time::interval(Duration::from_secs(POLL_INTERVAL_SECS));
    loop {
        interval.tick().await;
        poll_all_workspaces(&conn).await;
    }
}

/// Poll all active cmux workspaces
async fn poll_all_workspaces(conn: &DbConn) {
    let workspaces = match list_active_workspaces() {
        Ok(ws) => ws,
        Err(e) => {
            error!("autocompact: failed to list workspaces: {}", e);
            return;
        }
    };

    for workspace_id in workspaces {
        if let Err(e) = poll_workspace(conn, &workspace_id).await {
            error!("autocompact: workspace {} poll error: {}", workspace_id, e);
        }
    }
}

/// List active workspace IDs from cmux (returns e.g. ["workspace:0", "workspace:1"])
fn list_active_workspaces() -> Result<Vec<String>, String> {
    let output = Command::new("cmux")
        .args(["list-workspaces"])
        .output()
        .map_err(|e| format!("cmux list-workspaces failed: {}", e))?;

    if !output.status.success() {
        return Err(format!(
            "cmux list-workspaces exited {}: {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        ));
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    let workspaces: Vec<String> = stdout
        .lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty())
        .collect();

    Ok(workspaces)
}

/// Poll a single workspace: resolve session, query ctx%, apply threshold logic
async fn poll_workspace(conn: &DbConn, workspace_id: &str) -> Result<(), String> {
    // Step 1: Read screen content (D-01, D-03)
    let screen = read_screen(workspace_id)?;

    // Step 2: Parse CWD from shell prompt (D-02)
    let cwd = match parse_cwd_from_screen(&screen) {
        Some(cwd) => cwd,
        None => {
            // D-03: CWD not visible (Claude fullscreen) — skip this cycle, no log
            return Ok(());
        }
    };

    // Step 3: Resolve session_id from CWD (D-02)
    let session_id = match resolve_session_id(&cwd) {
        Some(id) => id,
        None => {
            // No JSONL found for this CWD — skip
            return Ok(());
        }
    };

    // Step 4: Query ctx% from database (D-05, D-06)
    let ctx_pct = match query_ctx_pct(conn, &session_id) {
        Some(pct) => pct,
        None => {
            // D-06: no turns → treat as 0%, skip workspace
            return Ok(());
        }
    };

    // Step 5: Read spinner state from screen
    let spinner_idle = is_spinner_idle(&screen);

    // Step 6: Apply threshold logic (D-07, D-08, D-09)
    apply_threshold(workspace_id, &session_id, ctx_pct, spinner_idle).await;

    Ok(())
}

/// Read terminal screen content for a workspace
fn read_screen(workspace_id: &str) -> Result<String, String> {
    let output = Command::new("cmux")
        .args(["read-screen", "--workspace", workspace_id])
        .output()
        .map_err(|e| format!("cmux read-screen failed: {}", e))?;

    if !output.status.success() {
        return Err(format!(
            "cmux read-screen exited {}: {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        ));
    }

    Ok(String::from_utf8_lossy(&output.stdout).to_string())
}

/// Parse CWD from shell prompt in screen content.
/// Looks for patterns like "username@host:/path/to/dir $" or "~/path $"
/// Returns None if no shell prompt visible (Claude is fullscreen — D-03).
fn parse_cwd_from_screen(screen: &str) -> Option<String> {
    for line in screen.lines() {
        let trimmed = line.trim();
        // Match common shell prompt patterns ending with $ or %
        if trimmed.ends_with('$') || trimmed.ends_with("$ ") || trimmed.ends_with('%') {
            // Pattern: "user@host:PATH $" — extract after last colon
            if let Some(colon_pos) = trimmed.rfind(':') {
                let path_part = &trimmed[colon_pos + 1..];
                let path = path_part
                    .trim_end_matches('$')
                    .trim_end_matches('%')
                    .trim_end_matches(' ')
                    .trim();
                if path.starts_with('/') || path.starts_with('~') {
                    return Some(expand_tilde(path));
                }
            }
            // Pattern: bare path before $ (zsh default prompt)
            if let Some(dollar_pos) = trimmed.rfind('$') {
                let path = trimmed[..dollar_pos].trim();
                if path.starts_with('/') || path.starts_with('~') {
                    return Some(expand_tilde(path));
                }
            }
        }
    }
    None
}

/// Expand ~ to the actual home directory
fn expand_tilde(path: &str) -> String {
    if path.starts_with('~') {
        let home = std::env::var("HOME").unwrap_or_default();
        path.replacen('~', &home, 1)
    } else {
        path.to_string()
    }
}

/// Resolve session_id UUID from CWD by scanning ~/.claude/projects/{encoded}/*.jsonl
/// Encoding (D-02): expand ~ → absolute, replace "/" with "-", strip leading "-"
/// This matches Claude's own URL-encoding for project paths.
fn resolve_session_id(cwd: &str) -> Option<String> {
    // URL-encode path: replace "/" with "-", strip leading separator
    let encoded = cwd.trim_start_matches('/').replace('/', "-");
    let home = std::env::var("HOME").unwrap_or_default();
    let projects_dir = PathBuf::from(&home)
        .join(".claude")
        .join("projects")
        .join(&encoded);

    // Find the most recently modified .jsonl file
    let entries = std::fs::read_dir(&projects_dir).ok()?;
    let mut jsonl_files: Vec<(std::time::SystemTime, PathBuf)> = entries
        .filter_map(|e| e.ok())
        .filter(|e| e.path().extension().map(|x| x == "jsonl").unwrap_or(false))
        .filter_map(|e| {
            let meta = e.metadata().ok()?;
            let modified = meta.modified().ok()?;
            Some((modified, e.path()))
        })
        .collect();

    jsonl_files.sort_by(|a, b| b.0.cmp(&a.0));

    // Extract session_id UUID from filename (format: {session_id}.jsonl)
    let latest = jsonl_files.first()?;
    let filename = latest.1.file_stem()?.to_string_lossy().to_string();

    // Validate it looks like a UUID (8-4-4-4-12 hex, 36 chars with 4 dashes)
    if filename.len() == 36 && filename.chars().filter(|&c| c == '-').count() == 4 {
        Some(filename)
    } else {
        None
    }
}

/// Query ctx% for a session from the database directly (D-05)
/// Returns None if session not found or no turns (D-06: treat as 0%, skip)
fn query_ctx_pct(conn: &DbConn, session_id: &str) -> Option<f64> {
    let conn = conn.lock().unwrap();
    db::get_session_ctx(&conn, session_id)
        .ok()
        .flatten()
}

/// Detect if spinner is idle (✳ U+2733) vs busy (braille chars U+2800-U+28FF)
/// Reuses logic from claude-snapshot (D-08)
/// Returns true (idle) by default — safe for 92% force path which ignores spinner
fn is_spinner_idle(screen: &str) -> bool {
    for line in screen.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with(IDLE_SPINNER) {
            return true;
        }
        // Check for busy spinner chars (braille block U+2800-U+28FF)
        if let Some(first_char) = trimmed.chars().next() {
            if ('\u{2800}'..='\u{28FF}').contains(&first_char) {
                return false; // Busy/thinking
            }
        }
    }
    // Default: assume idle if no spinner found
    true
}

/// Apply threshold logic and trigger compact if needed (D-07, D-09)
async fn apply_threshold(
    workspace_id: &str,
    session_id: &str,
    ctx_pct: f64,
    spinner_idle: bool,
) {
    if ctx_pct >= CTX_FORCE_THRESHOLD {
        // D-09: 92%+ → force compact regardless of spinner state
        warn!(
            "autocompact: workspace={} session={} ctx={:.1}% >= {}% FORCE COMPACT",
            workspace_id, session_id, ctx_pct, CTX_FORCE_THRESHOLD
        );
        crate::compact::trigger_compact(workspace_id, session_id, true).await;
    } else if ctx_pct >= CTX_COMPACT_THRESHOLD {
        if spinner_idle {
            // D-07: 80%+ and spinner idle (✳) → compact
            warn!(
                "autocompact: workspace={} session={} ctx={:.1}% >= {}% spinner=idle COMPACT",
                workspace_id, session_id, ctx_pct, CTX_COMPACT_THRESHOLD
            );
            crate::compact::trigger_compact(workspace_id, session_id, false).await;
        } else {
            // D-09: 80%+ but busy spinner → wait this cycle
            info!(
                "autocompact: workspace={} session={} ctx={:.1}% >= {}% spinner=busy WAIT",
                workspace_id, session_id, ctx_pct, CTX_COMPACT_THRESHOLD
            );
        }
    } else if ctx_pct >= CTX_WARN_THRESHOLD {
        // D-07: 65%+ → warn log only (CTX-01)
        warn!(
            "autocompact: workspace={} session={} ctx={:.1}% >= {}% WARN",
            workspace_id, session_id, ctx_pct, CTX_WARN_THRESHOLD
        );
    }
    // Below 65%: no action, no log
}
