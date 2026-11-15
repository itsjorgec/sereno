// v010_flow_runs_views — two read-only views over run history for the Data tab and dashboard SQL (ADR 0031 §3
// note 2026-11-15, D-57 note 2026-11-15).
//
// `runs` and `action_executions` hold every step's input and output; `actions` holds every config and `flows` the
// descriptions and tags. Query mode refuses all four by name. These views expose only what an automation-health
// dashboard needs: names, statuses, timestamps, counts and the engine's error code and message. No `input`,
// `output`, `config`, `description`, `tags` or execution `error` column is read.
//
// - `builtin_flow_runs` — one row per run. `duration_ms` is NULL while running. `error_*` come from `runs.error`
//   (`{ "code", "message", "action"? }`, `RunError.storedJSON`). `steps` counts the run's executions, `retries` sums
//   `attempt - 1`, `failed_step` is the slug (at run time, else the action's current one) of the first `failed`
//   execution. The trigger is `runs.trigger_action_id`, not a foreign key, so a deleted action gives NULLs.
// - `builtin_flows` — one row per Flow. `trigger_type` is the type of its trigger actions, `mixed` when they differ,
//   NULL without one. `last_run_*` is its newest run; `runs_24h` / `failures_24h` count runs started in the last
//   24 hours of SQLite's `now` (UTC text, the same format as `started_at`).
//
// The per-row subqueries seek `idx_action_executions_run_id_started_at` and `idx_runs_flow_id_started_at`; no index
// was added (timings in `FlowRunsViewTests`).
//
// The query guard compiles a statement that touches these tables a second time against a schema-only copy in which
// the views read renamed tables (`UserTables.checkViewOnlyTables`), so the view text lives in one function here,
// used by the migration with the real names and by the guard with the renamed ones. A later migration that changes
// either view must change that function's callers together.
import GRDB

/// SQL statements of migration `v010_flow_runs_views` (ADR 0031 §3, D-57).
enum V010FlowRunsViews {
    /// The tables the two views read, which a statement may read only through them.
    struct Sources {
        var runs = "runs"
        var executions = "action_executions"
        var flows = "flows"
        var actions = "actions"

        /// Every name, in a fixed order.
        var all: [String] {
            [runs, executions, flows, actions]
        }
    }

    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = views(reading: Sources())

    /// Both `CREATE VIEW` statements over `sources`.
    static func views(reading sources: Sources) -> [String] {
        [flowRunsView(sources), flowsView(sources)]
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
                WHERE e.run_id = r.id AND e.status = 'failed' ORDER BY e.started_at, e.id LIMIT 1) AS failed_step
        FROM \(s.runs) r
            LEFT JOIN \(s.flows) f ON f.id = r.flow_id
            LEFT JOIN \(s.actions) t ON t.id = r.trigger_action_id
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
                AND r.started_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day')) AS failures_24h
        FROM \(s.flows) f
        """
    }
}
