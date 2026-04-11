//! compact.rs — CTX compact trigger (Plan 01-03 full implementation)
//! D-10: write handoff → verify >2000 chars → restore new session → close old
//! D-11: ANY step failure → preserve old session intact, log error, return
//! D-12: handoff < 2000 chars = hard stop, no retry, no auto-close

use std::path::PathBuf;
use std::process::Command;
use std::time::{Duration, SystemTime};
use tracing::{error, info, warn};

/// Handoff directory (matches claude-snapshot/restore default)
const HANDOFF_DIR: &str = ".claude-handoffs";

/// Max seconds to wait for Claude to write the handoff file
const HANDOFF_WAIT_SECS: u64 = 180;

/// Poll interval when waiting for handoff file to appear
const POLL_INTERVAL_SECS: u64 = 5;

/// Max seconds to wait for Claude Code to start in new workspace
#[allow(dead_code)]
const RESTORE_TIMEOUT_SECS: u64 = 30;

/// Handoff quality gate: file must be larger than this many bytes (D-12)
const HANDOFF_MIN_BYTES: u64 = 2000;

/// Trigger handoff compact for a session.
///
/// # Arguments
/// * `workspace_id` — cmux workspace identifier e.g. "workspace:0"
/// * `session_id` — Claude session UUID (used for logging only)
/// * `force` — if true, compact regardless of spinner state (92%+ path)
///
/// # Fail-safe (D-11)
/// ANY failure preserves old session intact. Never forcibly closes Claude on error.
pub async fn trigger_compact(workspace_id: &str, session_id: &str, force: bool) {
    info!(
        "compact: starting compact workspace={} session={} force={}",
        workspace_id, session_id, force
    );

    // Step 1: Send handoff prompt and wait for Claude to write the file (D-10)
    let handoff_path = match write_handoff(workspace_id).await {
        Ok(path) => path,
        Err(e) => {
            error!(
                "compact: handoff write failed workspace={}: {} — preserving old session (D-11)",
                workspace_id, e
            );
            return;
        }
    };

    // Step 2: Verify handoff quality gate — must be > 2000 bytes (D-12)
    match verify_handoff_quality(&handoff_path) {
        Ok(size) => {
            info!(
                "compact: handoff quality OK size={} path={}",
                size,
                handoff_path.display()
            );
        }
        Err(e) => {
            error!(
                "compact: handoff quality FAILED workspace={}: {} — preserving old session (D-12)",
                workspace_id, e
            );
            // Clean up undersized handoff
            let _ = std::fs::remove_file(&handoff_path);
            return;
        }
    }

    // Step 3: Open new session via claude-restore (D-10)
    if let Err(e) = restore_new_session(&handoff_path) {
        error!(
            "compact: restore failed workspace={}: {} — preserving old session (D-11)",
            workspace_id, e
        );
        return;
    }

    info!(
        "compact: new session opened for workspace={}, closing old session",
        workspace_id
    );

    // Step 4: Close old workspace (D-10) — only reached after successful restore
    // D-11: if close fails, both sessions may be open — recoverable, not catastrophic
    if let Err(e) = close_old_workspace(workspace_id) {
        error!(
            "compact: close old workspace failed workspace={}: {} — both sessions may be open",
            workspace_id, e
        );
    } else {
        info!(
            "compact: compact complete workspace={} session={}",
            workspace_id, session_id
        );
    }
}

/// Derive the handoff file path for a workspace.
/// Pattern from claude-snapshot: ~/.claude-handoffs/ws{N}-{name}.md
/// We derive from workspace_id (e.g. "workspace:2" → "ws2").
/// Since we don't know the workspace name from here, we scan for the most recent
/// .md file in the handoff dir that matches ws{N}-*.md after the snapshot.
fn handoff_dir_path() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_default();
    PathBuf::from(home).join(HANDOFF_DIR)
}

/// Extract workspace number from workspace_id (e.g. "workspace:2" → "2")
fn workspace_number(workspace_id: &str) -> Option<&str> {
    workspace_id.strip_prefix("workspace:")
}

/// Send snapshot prompt to Claude in the workspace and wait for handoff file.
///
/// Pattern: cmux send → Claude writes handoff → we poll for the file.
/// claude-snapshot sends the same prompt pattern — we replicate it directly
/// for a single targeted workspace.
async fn write_handoff(workspace_id: &str) -> Result<PathBuf, String> {
    let handoff_dir = handoff_dir_path();
    std::fs::create_dir_all(&handoff_dir)
        .map_err(|e| format!("cannot create handoff dir: {}", e))?;

    let ws_num = workspace_number(workspace_id)
        .ok_or_else(|| format!("invalid workspace_id: {}", workspace_id))?;

    // Derive handoff path: ~/.claude-handoffs/ws{N}-autocompact.md
    // Using fixed suffix so we can identify our own files without knowing workspace name
    let handoff_filename = format!("ws{}-autocompact.md", ws_num);
    let handoff_path = handoff_dir.join(&handoff_filename);

    // Record time before sending prompt, so we can detect a newly-written file
    let before_time = SystemTime::now();

    // Write instruction to temp file (claude-snapshot pattern — avoids multiline send)
    let instr_file = {
        let tmp = format!("/tmp/autocompact-instr-{}", ws_num);
        let content = format!(
            "请把我们这次会话的完整上下文总结成一个 handoff 文档，用 Write 工具写到 {}。包含以下部分：\n\
            1. 任务目标：我们现在在做什么，最终想达成什么\n\
            2. 已完成步骤：按时间顺序，每一步做了什么、结果如何\n\
            3. 关键决策和权衡：遇到过哪些选择、为什么这么选\n\
            4. 当前状态：卡在哪里 / 下一步要做什么\n\
            5. 涉及的文件和符号：所有碰过的文件路径、关键函数/类名、配置键名\n\
            6. 环境和约定：任何 user preference、代码风格约定、已知坑\n\
            7. 未解决的问题：待确认的假设、待回答的问题\n\
            要详细到：我开一个全新的 Claude Code 会话，只读这个文件就能无缝接着干，不需要任何额外解释。文档写完后，告诉我文件路径和字数。",
            handoff_path.display()
        );
        std::fs::write(&tmp, content)
            .map_err(|e| format!("cannot write instr file: {}", e))?;
        tmp
    };

    // Send single-line command (no embedded newlines — claude-snapshot pattern)
    let short_cmd = format!(
        "请读取 {} 并按照其中的指示，用 Write 工具把 handoff 写到 {}",
        instr_file,
        handoff_path.display()
    );

    // cmux send --workspace workspace_id "<cmd>"
    let send = Command::new("cmux")
        .args(["send", "--workspace", workspace_id, &short_cmd])
        .output()
        .map_err(|e| format!("cmux send failed: {}", e))?;
    if !send.status.success() {
        let _ = std::fs::remove_file(&instr_file);
        return Err(format!(
            "cmux send exited {}: {}",
            send.status,
            String::from_utf8_lossy(&send.stderr)
        ));
    }

    // cmux send-key --workspace workspace_id Return
    let send_key = Command::new("cmux")
        .args(["send-key", "--workspace", workspace_id, "Return"])
        .output()
        .map_err(|e| format!("cmux send-key failed: {}", e))?;
    if !send_key.status.success() {
        let _ = std::fs::remove_file(&instr_file);
        return Err(format!(
            "cmux send-key exited {}: {}",
            send_key.status,
            String::from_utf8_lossy(&send_key.stderr)
        ));
    }

    info!(
        "compact: handoff prompt sent to workspace={}, waiting up to {}s for file",
        workspace_id, HANDOFF_WAIT_SECS
    );

    // Poll for handoff file to appear (written by Claude)
    let deadline = std::time::Instant::now() + Duration::from_secs(HANDOFF_WAIT_SECS);
    loop {
        if std::time::Instant::now() >= deadline {
            let _ = std::fs::remove_file(&instr_file);
            return Err(format!(
                "handoff file not written within {}s",
                HANDOFF_WAIT_SECS
            ));
        }

        if handoff_path.exists() {
            // Verify it was written AFTER we sent the prompt (not stale from previous cycle)
            if let Ok(meta) = std::fs::metadata(&handoff_path) {
                if let Ok(modified) = meta.modified() {
                    if modified >= before_time {
                        let _ = std::fs::remove_file(&instr_file);
                        return Ok(handoff_path);
                    }
                }
            }
        }

        tokio::time::sleep(Duration::from_secs(POLL_INTERVAL_SECS)).await;
    }
}

/// Verify handoff file is > 2000 bytes (D-12 quality gate)
fn verify_handoff_quality(path: &PathBuf) -> Result<u64, String> {
    let metadata = std::fs::metadata(path)
        .map_err(|e| format!("cannot stat handoff file {}: {}", path.display(), e))?;

    let size = metadata.len();
    if size <= HANDOFF_MIN_BYTES {
        Err(format!(
            "handoff file too small: {} bytes (must be > {})",
            size, HANDOFF_MIN_BYTES
        ))
    } else {
        Ok(size)
    }
}

/// Open new Claude session by running claude-restore on the handoff file.
/// claude-restore creates a new cmux workspace, starts claude-smart, sends restore prompt.
fn restore_new_session(handoff_path: &PathBuf) -> Result<(), String> {
    info!(
        "compact: running claude-restore on {}",
        handoff_path.display()
    );

    let output = Command::new("claude-restore")
        .arg(handoff_path.as_os_str())
        .output()
        .map_err(|e| format!("claude-restore exec failed: {}", e))?;

    if !output.status.success() {
        return Err(format!(
            "claude-restore exited {}: {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        ));
    }

    info!("compact: claude-restore completed successfully");
    Ok(())
}

/// Close the old workspace using cmux close-workspace.
/// Pattern from claude-cycle Phase 4: `cmux close-workspace --workspace workspace:N`
fn close_old_workspace(workspace_id: &str) -> Result<(), String> {
    warn!(
        "compact: closing old workspace={} (new session already restored)",
        workspace_id
    );

    let output = Command::new("cmux")
        .args(["close-workspace", "--workspace", workspace_id])
        .output()
        .map_err(|e| format!("cmux close-workspace exec failed: {}", e))?;

    if !output.status.success() {
        return Err(format!(
            "cmux close-workspace exited {}: {}",
            output.status,
            String::from_utf8_lossy(&output.stderr)
        ));
    }

    Ok(())
}
