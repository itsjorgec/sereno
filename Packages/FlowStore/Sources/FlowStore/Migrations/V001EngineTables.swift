// v001_engine_tables — the engine schema exactly as PRD §9.1 lists it (ADR 0002).
//
// Conventions applied throughout, and the reasons for them:
//
// - **Ids.** `flows`, `actions`, `runs` and `action_executions` use `TEXT PRIMARY KEY` holding a UUID string,
//   because the FlowEngine model is UUID-backed and ids must survive export/import (`.flow.json`, PRD §10) and
//   a future multi-store merge. Pure log tables (`edges`, `flow_versions`, `device_state_log`) use
//   `INTEGER PRIMARY KEY`: they are never referenced from outside the database, and an integer key is the
//   SQLite rowid, which is the cheapest thing SQLite can store.
//
// - **Timestamps** are `TEXT` holding ISO-8601 with milliseconds and a `Z` suffix
//   (`strftime('%Y-%m-%dT%H:%M:%fZ','now')`). Chosen over `REAL` Julian days or an integer epoch because the
//   format sorts lexicographically in the same order it sorts chronologically, is accepted directly by
//   SQLite's `date()`/`datetime()`/`unixepoch()` functions, is readable in the `sqlite3` CLI and in a
//   diagnostics export, and is byte-identical to the timestamps in the `.flow.json` export format (PRD §10).
//
// - **JSON columns** are `TEXT ... CHECK (json_valid(column))`. `json_valid` returns NULL for a NULL input, and
//   a CHECK constraint only fails on a false result, so the same expression admits NULL in the columns PRD §9.1
//   implies are optional (`runs.error`, `action_executions.input`/`output`/`error`).
//
// - **Booleans** are `INTEGER ... CHECK (col IN (0, 1))`, the SQLite convention GRDB maps `Bool` onto.
//
// - **Foreign keys** cascade from everything that belongs to a Flow. Log tables deliberately do *not* declare
//   foreign keys onto `actions` or `devices_cache` (see the comments on `runs` and `action_executions`).
import GRDB

/// SQL statements of migration `v001_engine_tables`, one per element (PRD §9.1, §9.2).
enum V001EngineTables {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    ///
    /// The text is reproduced verbatim in `sqlite_master`, so it is also what the committed
    /// `schema-v1.sql` regression fixture contains — keep it readable.
    static let statements: [String] = [
        flows,
        actions,
        edges,
        flowVersions,
        runs,
        actionExecutions,
        devicesCache,
        deviceStateLog,
        credentials,
        settings,
    ] + indexes

    // MARK: - Tables

    /// `flows(id, slug UNIQUE, name, description, enabled, version, created_at, updated_at, tags JSON)`.
    static let flows = """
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
    )
    """

    /// `actions(id, flow_id, slug, type, name, config JSON, position_x, position_y, notes, enabled,
    /// UNIQUE(flow_id, slug))`. The unique constraint is what makes `{{ steps.<slug> }}` addressable (PRD §6.1).
    static let actions = """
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
    )
    """

    /// `edges(id, flow_id, from_action_id, from_port, to_action_id)`. Edges are part of the Flow graph, so
    /// they cascade from both the Flow and the endpoints they connect.
    static let edges = """
    CREATE TABLE edges (
        id INTEGER PRIMARY KEY,
        flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
        from_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE,
        from_port TEXT NOT NULL,
        to_action_id TEXT NOT NULL REFERENCES actions(id) ON DELETE CASCADE
    )
    """

    /// `flow_versions(id, flow_id, version, snapshot JSON, saved_at)` — undo/history, keep last 50 (PRD §9.1).
    /// `AUTOINCREMENT` because the table is pruned: a reused rowid would make "the version after this one"
    /// ambiguous.
    static let flowVersions = """
    CREATE TABLE flow_versions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
        version INTEGER NOT NULL,
        snapshot TEXT NOT NULL CHECK (json_valid(snapshot)),
        saved_at TEXT NOT NULL,
        UNIQUE (flow_id, version)
    )
    """

    /// `runs(id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at, error JSON)`.
    ///
    /// `trigger_action_id` is **not** a foreign key: a run is an immutable audit record, and deleting or
    /// re-slugging the trigger action must not delete or rewrite history. The id is kept so the runs drawer
    /// can link back when the action still exists (DESIGN §9).
    static let runs = """
    CREATE TABLE runs (
        id TEXT PRIMARY KEY NOT NULL,
        flow_id TEXT NOT NULL REFERENCES flows(id) ON DELETE CASCADE,
        flow_version INTEGER NOT NULL,
        trigger_action_id TEXT,
        status TEXT NOT NULL,
        started_at TEXT NOT NULL,
        finished_at TEXT,
        error TEXT CHECK (json_valid(error))
    )
    """

    /// `action_executions(id, run_id, action_id, status, input JSON, output JSON, error JSON, started_at,
    /// finished_at, attempt)`. Cascades from `runs` so retention pruning deletes a run and its rows in one
    /// statement (PRD §9.1). `action_id` is not a foreign key, for the same reason as `runs.trigger_action_id`.
    static let actionExecutions = """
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
    )
    """

    /// `devices_cache(id, backend, name, room, type, capabilities JSON, last_seen, reachable)`. The id is the
    /// backend's own identifier (a HomeKit UUID string), so the cache can be refreshed without renumbering.
    static let devicesCache = """
    CREATE TABLE devices_cache (
        id TEXT PRIMARY KEY NOT NULL,
        backend TEXT NOT NULL,
        name TEXT NOT NULL,
        room TEXT,
        type TEXT NOT NULL,
        capabilities TEXT NOT NULL DEFAULT '[]' CHECK (json_valid(capabilities)),
        last_seen TEXT,
        reachable INTEGER NOT NULL DEFAULT 0 CHECK (reachable IN (0, 1))
    )
    """

    /// `device_state_log(id, device_id, capability, value JSON, observed_at)` — ring buffer, default 30 days
    /// (PRD §9.1). No foreign key onto `devices_cache`: history of a device that has since left the home is
    /// still the user's sensor data (goal 3), and the cache is a cache.
    static let deviceStateLog = """
    CREATE TABLE device_state_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        device_id TEXT NOT NULL,
        capability TEXT NOT NULL,
        value TEXT NOT NULL CHECK (json_valid(value)),
        observed_at TEXT NOT NULL
    )
    """

    /// `credentials(name, keychain_ref)` — the **name only**. The secret itself lives in the Keychain and is
    /// never written to SQLite, run logs or exports (PRD §5.5). `keychain_ref` is the opaque persistent
    /// reference returned by `SecItemAdd`, which is a lookup handle, not a secret.
    static let credentials = """
    CREATE TABLE credentials (
        name TEXT PRIMARY KEY NOT NULL,
        keychain_ref BLOB
    )
    """

    /// `settings(key, value JSON)` — a single-row-per-key store for app preferences (PRD §9.1).
    static let settings = """
    CREATE TABLE settings (
        key TEXT PRIMARY KEY NOT NULL,
        value TEXT CHECK (json_valid(value))
    )
    """

    // MARK: - Indexes

    /// Explicit indexes.
    ///
    /// Four foreign keys are already indexed implicitly and are deliberately not repeated here — a redundant
    /// index costs write throughput and file size for nothing:
    /// `actions(flow_id)` leads `UNIQUE (flow_id, slug)`, `flow_versions(flow_id)` leads
    /// `UNIQUE (flow_id, version)`, and `runs(flow_id)` leads `idx_runs_flow_id_started_at` below.
    static let indexes: [String] = [
        "CREATE INDEX idx_edges_flow_id ON edges(flow_id)",
        "CREATE INDEX idx_edges_from_action_id ON edges(from_action_id)",
        "CREATE INDEX idx_edges_to_action_id ON edges(to_action_id)",
        "CREATE INDEX idx_runs_flow_id_started_at ON runs(flow_id, started_at)",
        "CREATE INDEX idx_action_executions_run_id ON action_executions(run_id)",
        "CREATE INDEX idx_device_state_log_device_id_observed_at ON device_state_log(device_id, observed_at)",
    ]
}
