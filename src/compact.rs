//! compact.rs — CTX compact trigger (Plan 01-02 stub, 01-03 full impl)
//! Invoked by autocompact.rs when ctx% crosses threshold.
//! D-11: any failure → log error, preserve session, never force-kill Claude.

use tracing::{error, info, warn};

/// Trigger a compact operation on the given workspace.
///
/// - `workspace_id`: cmux workspace identifier (e.g. "workspace:0")
/// - `session_id`: Claude session UUID (for logging)
/// - `force`: true = 92%+ force path (spinner state ignored), false = 80%+ idle path
///
/// Stub implementation: logs intent only. Full implementation in Plan 01-03.
pub async fn trigger_compact(workspace_id: &str, session_id: &str, force: bool) {
    if force {
        warn!(
            "compact: FORCE compact triggered workspace={} session={}",
            workspace_id, session_id
        );
    } else {
        info!(
            "compact: compact triggered workspace={} session={}",
            workspace_id, session_id
        );
    }
    // TODO(01-03): implement full compact flow:
    //   1. Capture workspace snapshot (claude-snapshot)
    //   2. Send /compact command to Claude via cmux
    //   3. Wait for compact to complete (spinner idle)
    //   4. Verify session integrity
    //   5. D-11: on any failure, log error and abort (do NOT kill Claude)
    info!(
        "compact: stub — full implementation in Plan 01-03 (workspace={} force={})",
        workspace_id, force
    );
}
