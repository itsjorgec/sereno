CREATE INDEX idx_action_executions_run_id_started_at ON action_executions(run_id, started_at);

CREATE INDEX idx_device_state_log_device_id_observed_at ON device_state_log(device_id, observed_at);

CREATE INDEX idx_device_state_log_device_kind_capability_observed_at ON device_state_log(device_id, kind, capability, observed_at);

CREATE INDEX idx_device_state_log_observed_at ON device_state_log(observed_at);

CREATE INDEX idx_edges_flow_id ON edges(flow_id);

CREATE INDEX idx_edges_from_action_id ON edges(from_action_id);

CREATE INDEX idx_edges_to_action_id ON edges(to_action_id);

CREATE UNIQUE INDEX idx_flows_home_slug ON flows(coalesce(home_id, ''), slug);

CREATE INDEX idx_pending_approvals_flow_id_state ON pending_approvals(flow_id, state);

CREATE INDEX idx_pending_approvals_requested_at ON pending_approvals(requested_at);

CREATE INDEX idx_pending_approvals_run_id ON pending_approvals(run_id);

CREATE INDEX idx_pending_approvals_state_expires_at ON pending_approvals(state, expires_at);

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

CREATE TABLE approval_channels (
    id TEXT PRIMARY KEY NOT NULL,
    slug TEXT NOT NULL UNIQUE,
    kind TEXT NOT NULL CHECK (kind IN ('mac', 'slack', 'discord', 'teams')),
    name TEXT NOT NULL,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    config TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(config) AND json_type(config) = 'object'),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE capability_aliases (
    characteristic TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    unit TEXT,
    kind TEXT NOT NULL CHECK (kind IN ('toggle', 'number', 'text', 'list')),
    number_min REAL,
    number_max REAL,
    number_step REAL,
    list_values TEXT CHECK (list_values IS NULL OR json_valid(list_values)),
    treat_as TEXT,
    writable INTEGER NOT NULL DEFAULT 0 CHECK (writable IN (0, 1)),
    hidden INTEGER NOT NULL DEFAULT 0 CHECK (hidden IN (0, 1)),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE command_approvals (
    slug TEXT PRIMARY KEY NOT NULL,
    sha256 TEXT NOT NULL,
    approved_at TEXT NOT NULL,
    content BLOB NOT NULL CHECK (typeof(content) = 'blob' AND length(content) <= 262144),
    mac TEXT NOT NULL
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
, home_id TEXT, mcp_saved_at TEXT);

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
, removed_at TEXT, capability_names TEXT NOT NULL DEFAULT '{}' CHECK (json_valid(capability_names)), home_id TEXT);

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

CREATE TABLE "flows" (
    id TEXT PRIMARY KEY NOT NULL,
    slug TEXT NOT NULL,
    name TEXT NOT NULL,
    description TEXT,
    enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0, 1)),
    version INTEGER NOT NULL DEFAULT 1,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    tags TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(tags)),
    return_action TEXT,
    home_id TEXT REFERENCES homes(id)
);

CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);

CREATE TABLE homes (
    id TEXT PRIMARY KEY NOT NULL,
    name TEXT NOT NULL,
    is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
    removed_at TEXT,
    updated_at TEXT NOT NULL,
    latitude REAL CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90),
    longitude REAL CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
    CHECK ((latitude IS NULL) = (longitude IS NULL))
);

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

CREATE TABLE pending_approvals (
    id TEXT PRIMARY KEY NOT NULL,
    run_id TEXT NOT NULL REFERENCES runs(id) ON DELETE CASCADE,
    execution_id TEXT NOT NULL,
    flow_id TEXT NOT NULL,
    flow_version INTEGER NOT NULL,
    channel_id TEXT NOT NULL,
    token_hash BLOB NOT NULL UNIQUE CHECK (typeof(token_hash) = 'blob' AND length(token_hash) = 32),
    requested_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    on_timeout TEXT NOT NULL CHECK (on_timeout IN ('denied', 'approved')),
    responders TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(responders) AND json_type(responders) = 'array'),
    rendered_title TEXT,
    rendered_body TEXT,
    labels TEXT NOT NULL CHECK (json_valid(labels)),
    message_ref TEXT CHECK (message_ref IS NULL OR json_valid(message_ref)),
    state TEXT NOT NULL DEFAULT 'pending'
        CHECK (state IN ('pending', 'answered', 'timed_out', 'cancelled')),
    decision TEXT CHECK (decision IS NULL OR decision IN ('approved', 'denied', 'timed_out')),
    decided_by TEXT CHECK (decided_by IS NULL OR json_valid(decided_by)),
    decided_at TEXT,
    comment TEXT,
    refused_responders INTEGER NOT NULL DEFAULT 0
);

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
    l.previous, l.kind, c.home_id, h.name AS home
FROM device_state_log l LEFT JOIN devices_cache c ON c.id = l.device_id
    LEFT JOIN homes h ON h.id = c.home_id;

CREATE VIEW builtin_flow_runs AS
SELECT r.id, r.flow_id, f.slug AS flow_slug, f.name AS flow_name, f.enabled AS flow_enabled,
    t.slug AS trigger_slug, t.name AS trigger_name, t.type AS trigger_type,
    r.status, r.started_at, r.finished_at,
    CASE WHEN r.finished_at IS NULL THEN NULL
        ELSE CAST(round((julianday(r.finished_at) - julianday(r.started_at)) * 86400000) AS INTEGER)
    END AS duration_ms,
    json_extract(r.error, '$.code') AS error_code,
    json_extract(r.error, '$.message') AS error_message,
    json_extract(r.error, '$.action') AS error_action,
    (SELECT count(*) FROM action_executions e WHERE e.run_id = r.id) AS steps,
    (SELECT coalesce(sum(e.attempt - 1), 0) FROM action_executions e WHERE e.run_id = r.id) AS retries,
    (SELECT coalesce(e.action_slug, a.slug) FROM action_executions e
        LEFT JOIN actions a ON a.id = e.action_id
        WHERE e.run_id = r.id AND e.status = 'failed' ORDER BY e.started_at, e.id LIMIT 1) AS failed_step,
    f.home_id, h.name AS home
FROM runs r
    LEFT JOIN flows f ON f.id = r.flow_id
    LEFT JOIN actions t ON t.id = r.trigger_action_id
    LEFT JOIN homes h ON h.id = f.home_id;

CREATE VIEW builtin_flows AS
SELECT f.id, f.slug, f.name, f.enabled, f.version, f.created_at, f.updated_at,
    (SELECT CASE WHEN count(DISTINCT a.type) > 1 THEN 'mixed' ELSE min(a.type) END FROM actions a
        WHERE a.flow_id = f.id AND a.type IN ('device_event', 'schedule', 'webhook')) AS trigger_type,
    (SELECT r.started_at FROM runs r WHERE r.flow_id = f.id
        ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_at,
    (SELECT r.status FROM runs r WHERE r.flow_id = f.id
        ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_status,
    (SELECT count(*) FROM runs r WHERE r.flow_id = f.id
        AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS runs_24h,
    (SELECT count(*) FROM runs r WHERE r.flow_id = f.id AND r.status = 'failed'
        AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS failures_24h,
    f.home_id, h.name AS home
FROM flows f
    LEFT JOIN homes h ON h.id = f.home_id;
