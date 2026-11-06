CREATE INDEX idx_action_executions_run_id_started_at ON action_executions(run_id, started_at);

CREATE INDEX idx_device_state_log_device_id_observed_at ON device_state_log(device_id, observed_at);

CREATE INDEX idx_device_state_log_device_kind_capability_observed_at ON device_state_log(device_id, kind, capability, observed_at);

CREATE INDEX idx_device_state_log_observed_at ON device_state_log(observed_at);

CREATE INDEX idx_edges_flow_id ON edges(flow_id);

CREATE INDEX idx_edges_from_action_id ON edges(from_action_id);

CREATE INDEX idx_edges_to_action_id ON edges(to_action_id);

CREATE INDEX idx_runs_flow_id_started_at ON runs(flow_id, started_at);

CREATE INDEX idx_runs_started_at ON runs(started_at);

CREATE INDEX idx_runs_status_started_at ON runs(status, started_at);

CREATE TABLE action_executions (
    id TEXT PRIMARY KEY NOT NULL,
    run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
    action_id TEXT NOT NULL,
    status TEXT NOT NULL,
    input TEXT CHECK (json_valid(input)),
    output TEXT CHECK (json_valid(output)),
    error TEXT CHECK (json_valid(error)),
    started_at TEXT NOT NULL,
    finished_at TEXT,
    attempt INTEGER NOT NULL DEFAULT 1
, parent_execution_id TEXT, port TEXT, action_slug TEXT, action_type TEXT);

CREATE TABLE actions (
    id TEXT PRIMARY KEY NOT NULL,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    slug TEXT NOT NULL,
    type TEXT NOT NULL,
    name TEXT NOT NULL,
    config TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(config)),
    position_x REAL NOT NULL DEFAULT 0,
    position_y REAL NOT NULL DEFAULT 0,
    notes TEXT,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    UNIQUE (flow_id, slug)
);

CREATE TABLE credentials (
    name TEXT PRIMARY KEY NOT NULL,
    keychain_ref BLOB
, kind TEXT NOT NULL DEFAULT 'custom', created_at TEXT, last_used_at TEXT, note TEXT);

CREATE TABLE dashboards (
    id TEXT PRIMARY KEY,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    description TEXT,
    definition TEXT NOT NULL CHECK (json_valid(definition)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE device_state_log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    device_id TEXT NOT NULL,
    capability TEXT NOT NULL,
    value TEXT NOT NULL CHECK (json_valid(value)),
    observed_at TEXT NOT NULL
, previous TEXT CHECK (previous IS NULL OR json_valid(previous)), kind TEXT NOT NULL DEFAULT 'state' CHECK (kind IN ('state', 'reachability', 'added', 'removed')));

CREATE TABLE devices_cache (
    id TEXT PRIMARY KEY NOT NULL,
    backend TEXT NOT NULL,
    name TEXT NOT NULL,
    room TEXT,
    type TEXT NOT NULL,
    capabilities TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(capabilities)),
    last_seen TEXT,
    reachable INTEGER NOT NULL DEFAULT 0 CHECK (reachable IN (0, 1))
, removed_at TEXT, capability_names TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(capability_names)));

CREATE TABLE edges (
    id INTEGER PRIMARY KEY,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    from_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE,
    from_port TEXT NOT NULL,
    to_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE
);

CREATE TABLE flow_versions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    version INTEGER NOT NULL,
    snapshot TEXT NOT NULL CHECK (json_valid(snapshot)),
    saved_at TEXT NOT NULL,
    UNIQUE (flow_id, version)
);

CREATE TABLE flows (
    id TEXT PRIMARY KEY NOT NULL,
    slug TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    description TEXT,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    tags TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(tags))
, return_action TEXT);

CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);

CREATE TABLE meta_user_table_columns (
    "table" TEXT NOT NULL,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    created_at TEXT NOT NULL,
    PRIMARY KEY ("table", name)
);

CREATE TABLE meta_user_tables (
    "table" TEXT PRIMARY KEY,
    created_at TEXT NOT NULL
, retention_days INTEGER);

CREATE TABLE runs (
    id TEXT PRIMARY KEY NOT NULL,
    flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
    flow_version INTEGER NOT NULL,
    trigger_action_id TEXT,
    status TEXT NOT NULL,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    error TEXT CHECK (json_valid(error))
, parent_run_id TEXT, depth INTEGER NOT NULL DEFAULT 0);

CREATE TABLE settings (
    key TEXT PRIMARY KEY NOT NULL,
    value TEXT CHECK (json_valid(value))
);

CREATE TABLE sqlite_sequence(name,seq);

CREATE VIEW builtin_device_events AS
SELECT l.id, l.observed_at, l.device_id, c.name AS device_name, c.room, l.capability, l.value,
    l.previous, l.kind
FROM device_state_log l LEFT JOIN devices_cache c ON c.id = l.device_id;
