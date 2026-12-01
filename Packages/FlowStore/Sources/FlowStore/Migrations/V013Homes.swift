// v013_homes — HomeKit homes as first-class values (ADR 0041 §1, §3, §7; open questions 1 and 5).
//
// - `homes` — a cache of the homes HomeKit reports, like `devices_cache`: it names a home while HomeKit is not
//   connected, and `removed_at` marks a home that disappeared (open question 5) without deleting it. `latitude` /
//   `longitude` are the home's own location for solar schedules (open question 1), both or neither; NULL falls back
//   to Settings › General. An engine table read only through the built-in views (the query guard refuses it by
//   name, `UserTables.viewOnlyTables`).
// - `flows` is rebuilt (SQLite cannot drop the column `UNIQUE` on `slug`): the same columns plus `home_id`
//   (`REFERENCES homes(id)`, NULL = unassigned), and slugs unique per home through
//   `idx_flows_home_slug ON flows(coalesce(home_id, ''), slug)` (the `coalesce` keeps two unassigned Flows from
//   sharing a slug, which a plain `UNIQUE(home_id, slug)` would allow). GRDB runs a migration with foreign keys off
//   and checks them at the end, so dropping the old table cascades nothing; the three views that read `flows` or
//   `devices_cache` are dropped first and recreated last. Every existing Flow is unassigned until the home
//   assignment pass (FlowServices, ADR 0041 §10).
// - `devices_cache.home_id` (NULL until the hub next reports the device) and `dashboards.home_id` (NULL = All
//   homes, what every existing dashboard shows).
// - The built-in views gain `home_id` and `home` (the name) as their last columns: `builtin_device_events` through
//   `devices_cache.home_id`, `builtin_flow_runs` and `builtin_flows` through `flows.home_id`. No home column on
//   `device_state_log` or `runs`: a Flow never changes home, and HomeKit moves an accessory only by re-adding it.
//
// As in v010, the view text lives in one function used by the migration with the real names and by the query
// guard's second compile with the view-only tables renamed (`ViewOnlyCheck`). v010's statements stay frozen.
import GRDB

/// SQL statements of migration `v013_homes` (ADR 0041).
enum V013Homes {
    /// The tables the built-in views read that a statement may read only through them.
    struct Sources {
        var runs = "runs"
        var executions = "action_executions"
        var flows = "flows"
        var actions = "actions"
        var homes = "homes"

        /// Every name, in a fixed order.
        var all: [String] {
            [runs, executions, flows, actions, homes]
        }
    }

    /// The views ``views(reading:)`` returns, in its order.
    static let viewNames = ["builtin_device_events", "builtin_flow_runs", "builtin_flows"]

    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        "DROP VIEW builtin_device_events",
        "DROP VIEW builtin_flow_runs",
        "DROP VIEW builtin_flows",
        """
        CREATE TABLE homes (
            id TEXT PRIMARY KEY NOT NULL,
            name TEXT NOT NULL,
            is_primary INTEGER NOT NULL DEFAULT 0 CHECK (is_primary IN (0, 1)),
            removed_at TEXT,
            updated_at TEXT NOT NULL,
            latitude REAL CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90),
            longitude REAL CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
            CHECK ((latitude IS NULL) = (longitude IS NULL))
        )
        """,
        """
        CREATE TABLE flows_v013 (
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
        )
        """,
        """
        INSERT INTO flows_v013
            (id, slug, name, description, enabled, version, created_at, updated_at, tags, return_action, home_id)
        SELECT id, slug, name, description, enabled, version, created_at, updated_at, tags, return_action, NULL
        FROM flows
        """,
        "DROP TABLE flows",
        "ALTER TABLE flows_v013 RENAME TO flows",
        "CREATE UNIQUE INDEX idx_flows_home_slug ON flows(coalesce(home_id, ''), slug)",
        "ALTER TABLE devices_cache ADD COLUMN home_id TEXT",
        "ALTER TABLE dashboards ADD COLUMN home_id TEXT",
    ] + views(reading: Sources())

    /// The three `CREATE VIEW` statements over `sources`, in ``viewNames`` order.
    static func views(reading sources: Sources) -> [String] {
        [deviceEventsView(sources), flowRunsView(sources), flowsView(sources)]
    }

    static func deviceEventsView(_ s: Sources) -> String {
        """
        CREATE VIEW builtin_device_events AS
        SELECT l.id, l.observed_at, l.device_id, c.name AS device_name, c.room, l.capability, l.value,
            l.previous, l.kind, c.home_id, h.name AS home
        FROM device_state_log l LEFT JOIN devices_cache c ON c.id = l.device_id
            LEFT JOIN \(s.homes) h ON h.id = c.home_id
        """
    }

    static func flowRunsView(_ s: Sources) -> String {
        """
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
            (SELECT count(*) FROM \(s.executions) e WHERE e.run_id = r.id) AS steps,
            (SELECT coalesce(sum(e.attempt - 1), 0) FROM \(s.executions) e WHERE e.run_id = r.id) AS retries,
            (SELECT coalesce(e.action_slug, a.slug) FROM \(s.executions) e
                LEFT JOIN \(s.actions) a ON a.id = e.action_id
                WHERE e.run_id = r.id AND e.status = 'failed' ORDER BY e.started_at, e.id LIMIT 1) AS failed_step,
            f.home_id, h.name AS home
        FROM \(s.runs) r
            LEFT JOIN \(s.flows) f ON f.id = r.flow_id
            LEFT JOIN \(s.actions) t ON t.id = r.trigger_action_id
            LEFT JOIN \(s.homes) h ON h.id = f.home_id
        """
    }

    static func flowsView(_ s: Sources) -> String {
        """
        CREATE VIEW builtin_flows AS
        SELECT f.id, f.slug, f.name, f.enabled, f.version, f.created_at, f.updated_at,
            (SELECT CASE WHEN count(DISTINCT a.type) > 1 THEN 'mixed' ELSE min(a.type) END FROM \(s.actions) a
                WHERE a.flow_id = f.id AND a.type IN ('device_event', 'schedule', 'webhook')) AS trigger_type,
            (SELECT r.started_at FROM \(s.runs) r WHERE r.flow_id = f.id
                ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_at,
            (SELECT r.status FROM \(s.runs) r WHERE r.flow_id = f.id
                ORDER BY r.started_at DESC, r.id DESC LIMIT 1) AS last_run_status,
            (SELECT count(*) FROM \(s.runs) r WHERE r.flow_id = f.id
                AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS runs_24h,
            (SELECT count(*) FROM \(s.runs) r WHERE r.flow_id = f.id AND r.status = 'failed'
                AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS failures_24h,
            f.home_id, h.name AS home
        FROM \(s.flows) f
            LEFT JOIN \(s.homes) h ON h.id = f.home_id
        """
    }
}
