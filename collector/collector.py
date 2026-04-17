#!/usr/bin/env python3
"""
Metrics Collector Daemon — 每 30 秒从多个数据源采集指标写入 unified.db。

数据源：
  1. Claude Code session files (*.jsonl) → token_usage
  2. Route stats.db → routing_events
  3. Health cache.db → capability_health
  4. Session state.db → session_state_log

用法:
  python3 collector.py          # 前台运行
  python3 collector.py --once   # 跑一次就退出（测试用）
"""

import json
import logging
import os
import sqlite3
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from cost_calculator import calculate_cost, calculate_shadow_cost, normalize_channel

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

UNIFIED_DB = Path(__file__).parent / "unified.db"
SCHEMA_SQL = Path(__file__).parent / "schema.sql"
LOG_FILE = Path(__file__).parent / "collector.log"

CLAUDE_PROJECTS = Path.home() / ".claude" / "projects" / "-Users-alex"
CODEX_SESSIONS_DIR = Path.home() / ".codex" / "sessions"
ROUTE_STATS_DB = Path.home() / ".openclaw" / "skills" / "codex-router" / "stats.db"
HEALTH_CACHE_DB = Path.home() / ".openclaw" / "skills" / "codex-router" / "cache" / "health_cache.db"
SESSION_STATE_DB = Path.home() / ".openclaw" / "skills" / "codex-router" / "state" / "session_state.db"

COLLECT_INTERVAL = 30  # seconds

STATE_FILE = Path(__file__).parent / "collector_state.json"


def _load_state() -> dict:
    if STATE_FILE.exists():
        try:
            return json.loads(STATE_FILE.read_text())
        except Exception:
            pass
    return {"last_route_id": 0, "last_health_check": 0, "last_session_check": 0, "last_jsonl_positions": {}, "codex_processed_sessions": []}


def _save_state():
    STATE_FILE.write_text(json.dumps(_state, indent=2))


_state = _load_state()

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    handlers=[
        logging.FileHandler(str(LOG_FILE)),
        logging.StreamHandler(),
    ],
)
log = logging.getLogger("collector")

# ---------------------------------------------------------------------------
# DB init
# ---------------------------------------------------------------------------


def init_db() -> sqlite3.Connection:
    conn = sqlite3.connect(str(UNIFIED_DB))
    conn.execute("PRAGMA journal_mode=WAL")
    if SCHEMA_SQL.exists():
        conn.executescript(SCHEMA_SQL.read_text())
    conn.commit()
    return conn


# ---------------------------------------------------------------------------
# Shared insert helper
# ---------------------------------------------------------------------------


def _insert_usage(conn: sqlite3.Connection, usage: dict):
    """Upsert a token_usage record keyed by msg_id.

    Claude Code's jsonl writes the same assistant message 2-3 times as
    streaming progresses, with output_tokens monotonically increasing across
    intermediate states. Dedup by INSERT OR IGNORE won't work—each intermediate
    state has different token counts. Instead we upsert on msg_id, keeping the
    largest output_tokens (= final state).

    Codex path has no msg_id concept and stores NULL; SQLite's UNIQUE index
    allows multiple NULLs, so codex rows are inserted independently without
    conflict.
    """
    msg_id = usage.get("msg_id") or None
    conn.execute(
        """INSERT INTO token_usage
           (timestamp, session_id, channel, input_tokens, output_tokens,
            thinking_tokens, cache_creation_tokens, cache_read_tokens,
            cost_usd, shadow_cost_usd, task_description, source, msg_id)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(msg_id) DO UPDATE SET
             timestamp = excluded.timestamp,
             input_tokens = excluded.input_tokens,
             output_tokens = excluded.output_tokens,
             thinking_tokens = excluded.thinking_tokens,
             cache_creation_tokens = excluded.cache_creation_tokens,
             cache_read_tokens = excluded.cache_read_tokens,
             cost_usd = excluded.cost_usd,
             shadow_cost_usd = excluded.shadow_cost_usd
           WHERE excluded.output_tokens >= token_usage.output_tokens""",
        (usage["timestamp"], usage["session_id"], usage["channel"],
         usage["input_tokens"], usage["output_tokens"],
         usage["thinking_tokens"], usage.get("cache_creation_tokens", 0),
         usage.get("cache_read_tokens", 0), usage["cost_usd"],
         usage.get("shadow_cost_usd", 0.0),
         usage.get("task_description", ""), usage["source"], msg_id),
    )


# ---------------------------------------------------------------------------
# Source 1: Claude Code session files → token_usage
# ---------------------------------------------------------------------------


def _parse_usage_from_jsonl_line(line: str):
    """Extract token usage from a single jsonl line."""
    try:
        data = json.loads(line)
    except json.JSONDecodeError:
        return None

    msg = data.get("message", {})
    if msg.get("role") != "assistant":
        return None

    usage = msg.get("usage", {})
    if not usage:
        return None

    input_tokens = usage.get("input_tokens", 0)
    output_tokens = usage.get("output_tokens", 0)
    cache_creation_tokens = usage.get("cache_creation_input_tokens", 0)
    cache_read_tokens = usage.get("cache_read_input_tokens", 0)

    # Thinking tokens: check cache_creation for ephemeral thinking
    thinking = 0
    cache = usage.get("cache_creation", {})
    if cache:
        thinking = cache.get("ephemeral_5m_input_tokens", 0)

    if input_tokens == 0 and output_tokens == 0 and cache_creation_tokens == 0 and cache_read_tokens == 0:
        return None

    model = msg.get("model", "unknown")
    session_id = data.get("sessionId", "")
    timestamp = data.get("timestamp", "")

    # Parse ISO timestamp to epoch
    ts = int(time.time())
    if timestamp:
        try:
            dt = datetime.fromisoformat(timestamp.replace("Z", "+00:00"))
            ts = int(dt.timestamp())
        except Exception:
            pass

    channel = normalize_channel(model)
    cost = calculate_cost(channel, input_tokens, output_tokens, cache_creation_tokens, cache_read_tokens)
    shadow = calculate_shadow_cost(channel, input_tokens, output_tokens, cache_read_tokens)

    source = data.get("entrypoint", "cli")
    if source == "cli":
        source = "terminal"

    return {
        "timestamp": ts,
        "session_id": session_id,
        "channel": channel,
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "thinking_tokens": thinking,
        "cache_creation_tokens": cache_creation_tokens,
        "cache_read_tokens": cache_read_tokens,
        "cost_usd": cost,
        "shadow_cost_usd": shadow,
        "task_description": "",
        "source": source,
        "msg_id": msg.get("id", ""),
    }


def collect_token_usage(conn: sqlite3.Connection):
    """Scan recent jsonl files for new token usage entries."""
    if not CLAUDE_PROJECTS.exists():
        return

    # Get the 5 most recently modified jsonl files
    jsonl_files = sorted(
        CLAUDE_PROJECTS.glob("*.jsonl"),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )[:5]

    count = 0
    for jf in jsonl_files:
        fname = jf.name
        last_pos = _state["last_jsonl_positions"].get(fname, 0)
        current_size = jf.stat().st_size

        if current_size <= last_pos:
            continue

        try:
            with open(jf, "r", encoding="utf-8", errors="replace") as f:
                f.seek(last_pos)
                for line in f:
                    line = line.strip()
                    if not line:
                        continue
                    usage = _parse_usage_from_jsonl_line(line)
                    if usage:
                        _insert_usage(conn, usage)
                        count += 1
                new_pos = f.tell()
        except Exception as e:
            log.warning(f"Error reading {fname}: {e}")
            new_pos = last_pos

        _state["last_jsonl_positions"][fname] = new_pos

    if count:
        conn.commit()
        log.info(f"token_usage: +{count} records")


# ---------------------------------------------------------------------------
# Source 1b: Codex CLI session jsonl → token_usage
# ---------------------------------------------------------------------------


def _extract_codex_session_usage(jsonl_path: Path):
    """Extract final token usage from a Codex session jsonl file.

    Codex stores per-turn token_count events in session jsonl files.
    We read the last task_complete event's preceding token_count
    to get the cumulative total_token_usage for that session.
    """
    results = []
    session_id = ""
    session_ts = 0
    model_raw = "gpt-5.4-mini"  # default

    # Collect all token_count events with total_token_usage
    token_counts = []

    try:
        with open(jsonl_path, "r", encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    d = json.loads(line)
                except json.JSONDecodeError:
                    continue

                if d.get("type") == "session_meta":
                    p = d.get("payload", {})
                    session_id = p.get("id", "")
                    ts_str = p.get("timestamp", "")
                    if ts_str:
                        try:
                            from datetime import datetime, timezone
                            dt = datetime.fromisoformat(ts_str.replace("Z", "+00:00"))
                            session_ts = int(dt.timestamp())
                        except Exception:
                            pass

                if d.get("type") == "event_msg":
                    p = d.get("payload", {})

                    if p.get("type") == "token_count" and p.get("info"):
                        total = p["info"].get("total_token_usage", {})
                        if total:
                            token_counts.append(total)

    except Exception:
        return []

    # Use the last token_count as the session total
    if not token_counts:
        return []

    total = token_counts[-1]
    input_tokens = total.get("input_tokens", 0)
    cached_tokens = total.get("cached_input_tokens", 0)
    output_tokens = total.get("output_tokens", 0)
    reasoning_tokens = total.get("reasoning_output_tokens", 0)

    if input_tokens == 0 and output_tokens == 0:
        return []

    channel = normalize_channel(model_raw)
    cost = calculate_cost(channel, input_tokens, output_tokens, 0, cached_tokens)
    shadow = calculate_shadow_cost(channel, input_tokens, output_tokens, cached_tokens)

    return [{
        "timestamp": session_ts,
        "session_id": session_id,
        "channel": channel,
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "thinking_tokens": reasoning_tokens,
        "cache_creation_tokens": 0,
        "cache_read_tokens": cached_tokens,
        "cost_usd": cost,
        "shadow_cost_usd": shadow,
        "task_description": "",
        "source": "codex_cli",
    }]


def collect_codex_usage(conn: sqlite3.Connection):
    """Scan Codex session jsonl files for new token usage."""
    if not CODEX_SESSIONS_DIR.exists():
        return

    processed = set(_state.get("codex_processed_sessions", []))

    # Find all session jsonl files
    jsonl_files = sorted(CODEX_SESSIONS_DIR.rglob("*.jsonl"))

    count = 0
    new_processed = []
    for jf in jsonl_files:
        fname = jf.name
        if fname in processed:
            continue

        usages = _extract_codex_session_usage(jf)
        for usage in usages:
            _insert_usage(conn, usage)
            count += 1

        new_processed.append(fname)

    if new_processed:
        processed.update(new_processed)
        _state["codex_processed_sessions"] = list(processed)

    if count:
        conn.commit()
        log.info(f"codex_usage: +{count} records")


# ---------------------------------------------------------------------------
# Source 2: Route stats.db → routing_events
# ---------------------------------------------------------------------------


def collect_routing_events(conn: sqlite3.Connection):
    """Import new routing events from stats.db."""
    if not ROUTE_STATS_DB.exists():
        return

    try:
        src = sqlite3.connect(str(ROUTE_STATS_DB))
        rows = src.execute(
            "SELECT id, timestamp, task, suggested_engine, actual_engine, "
            "was_override, response_time_s, fallback FROM route_log WHERE id > ? ORDER BY id",
            (_state["last_route_id"],),
        ).fetchall()
        src.close()
    except Exception as e:
        log.warning(f"Error reading stats.db: {e}")
        return

    count = 0
    for row in rows:
        rid, ts, task, suggested, actual, override, latency, fallback = row
        import hashlib
        task_hash = hashlib.sha256(task.encode()).hexdigest()[:16]
        conn.execute(
            """INSERT INTO routing_events
               (timestamp, session_id, task_hash, suggested_engine, actual_engine,
                was_override, was_cached, matcher_score, router_mode, latency_ms, pre_flight_triggered)
               VALUES (?, ?, ?, ?, ?, ?, 0, 0, ?, ?, 0)""",
            (int(ts), "", task_hash, suggested, actual, int(override),
             "hybrid_fallback" if fallback else "legacy",
             int(latency * 1000)),
        )
        _state["last_route_id"] = rid
        count += 1

    if count:
        conn.commit()
        log.info(f"routing_events: +{count} records")


# ---------------------------------------------------------------------------
# Source 3: Health cache.db → capability_health
# ---------------------------------------------------------------------------


def collect_health_status(conn: sqlite3.Connection):
    """Snapshot health status into capability_health table."""
    if not HEALTH_CACHE_DB.exists():
        return

    now = int(time.time())
    # Only snapshot every 5 minutes
    if now - _state["last_health_check"] < 300:
        return

    try:
        src = sqlite3.connect(str(HEALTH_CACHE_DB))
        rows = src.execute(
            "SELECT name, status, checked_at, detail FROM health_cache"
        ).fetchall()
        src.close()
    except Exception as e:
        log.warning(f"Error reading health_cache.db: {e}")
        return

    count = 0
    for name, status, checked_at, detail in rows:
        conn.execute(
            """INSERT INTO capability_health
               (timestamp, capability_name, status, check_duration_ms, error_message)
               VALUES (?, ?, ?, 0, ?)""",
            (int(checked_at), name, status, detail or ""),
        )
        count += 1

    if count:
        conn.commit()
        _state["last_health_check"] = now
        log.info(f"capability_health: +{count} records")


# ---------------------------------------------------------------------------
# Source 4: Session state.db → session_state_log
# ---------------------------------------------------------------------------


def collect_session_state(conn: sqlite3.Connection):
    """Snapshot session lock state."""
    if not SESSION_STATE_DB.exists():
        return

    now = int(time.time())
    if now - _state["last_session_check"] < 60:
        return

    try:
        src = sqlite3.connect(str(SESSION_STATE_DB))
        rows = src.execute(
            "SELECT session_id, locked_skill, locked_at, compact_done, last_activity FROM active_sessions"
        ).fetchall()
        src.close()
    except Exception as e:
        log.warning(f"Error reading session_state.db: {e}")
        return

    for sid, skill, locked_at, compact, last_act in rows:
        conn.execute(
            """INSERT INTO session_state_log
               (timestamp, session_id, event, skill_name, details)
               VALUES (?, ?, 'snapshot', ?, ?)""",
            (now, sid, skill or "", json.dumps({"compact_done": bool(compact), "last_activity": last_act})),
        )

    if rows:
        conn.commit()
        _state["last_session_check"] = now
        log.info(f"session_state_log: +{len(rows)} records")


# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------


def collect_once(conn: sqlite3.Connection):
    """Run all collectors once."""
    collect_token_usage(conn)
    collect_codex_usage(conn)
    collect_routing_events(conn)
    collect_health_status(conn)
    collect_session_state(conn)
    _save_state()


def main():
    once = "--once" in sys.argv

    log.info(f"Collector starting (mode={'once' if once else 'daemon'}, db={UNIFIED_DB})")

    conn = init_db()

    if once:
        collect_once(conn)
        # Print summary
        for table in ["token_usage", "routing_events", "capability_health", "session_state_log"]:
            count = conn.execute(f"SELECT COUNT(*) FROM {table}").fetchone()[0]
            log.info(f"  {table}: {count} total records")
        conn.close()
        return

    # Daemon loop
    while True:
        try:
            collect_once(conn)
        except Exception as e:
            log.error(f"Collection cycle error: {e}")
        time.sleep(COLLECT_INTERVAL)


if __name__ == "__main__":
    main()
