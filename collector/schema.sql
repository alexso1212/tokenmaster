-- Unified Metrics Database Schema
-- Created: 2026-04-08

CREATE TABLE IF NOT EXISTS token_usage (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  session_id TEXT,
  channel TEXT,
  input_tokens INTEGER,
  output_tokens INTEGER,
  thinking_tokens INTEGER DEFAULT 0,
  cache_creation_tokens INTEGER DEFAULT 0,
  cache_read_tokens INTEGER DEFAULT 0,
  cost_usd REAL DEFAULT 0.0,
  shadow_cost_usd REAL DEFAULT 0.0,
  task_description TEXT,
  source TEXT
);

CREATE TABLE IF NOT EXISTS routing_events (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  session_id TEXT,
  task_hash TEXT,
  suggested_engine TEXT,
  actual_engine TEXT,
  was_override INTEGER DEFAULT 0,
  was_cached INTEGER DEFAULT 0,
  matcher_score REAL,
  router_mode TEXT,
  latency_ms INTEGER,
  pre_flight_triggered INTEGER DEFAULT 0
);

CREATE TABLE IF NOT EXISTS capability_health (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  capability_name TEXT,
  status TEXT,
  check_duration_ms INTEGER,
  error_message TEXT
);

CREATE TABLE IF NOT EXISTS session_state_log (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  session_id TEXT,
  event TEXT,
  skill_name TEXT,
  details TEXT
);

CREATE TABLE IF NOT EXISTS quota_snapshots (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  provider TEXT,
  usage_pct REAL,
  reset_at INTEGER
);

CREATE TABLE IF NOT EXISTS alerts (
  id INTEGER PRIMARY KEY,
  timestamp INTEGER,
  severity TEXT,
  category TEXT,
  message TEXT,
  resolved INTEGER DEFAULT 0
);

-- Indexes for common queries
CREATE INDEX IF NOT EXISTS idx_token_timestamp ON token_usage(timestamp);
CREATE INDEX IF NOT EXISTS idx_token_channel ON token_usage(channel);
CREATE INDEX IF NOT EXISTS idx_routing_timestamp ON routing_events(timestamp);
CREATE INDEX IF NOT EXISTS idx_health_timestamp ON capability_health(timestamp);
