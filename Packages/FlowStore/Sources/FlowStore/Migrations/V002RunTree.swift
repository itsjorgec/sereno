// v002_run_tree — the columns the runner's records need beyond PRD §9.1, and the runs-drawer indexes
// (ADR 0023 §6, PRD §11.8, DESIGN §9).
//
// Every statement is additive: `ALTER TABLE … ADD COLUMN` with a nullable column or a constant default, so a
// database written by a v001 build migrates in place without rewriting a single row. The one `DROP INDEX`
// removes an index the new composite index makes redundant (it leads with the same column).
import GRDB

/// SQL statements of migration `v002_run_tree`, one per element (ADR 0023 §6, PRD §9.2).
enum V002RunTree {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = columns + [backfillActionSlug] + indexes

    // MARK: - Columns

    /// New columns, grouped by table.
    ///
    /// - `flows.return_action` — the Flow-return marker (PRD §7.2 A8, D-06). PRD §9.1 has no column for it;
    ///   without one a saved Flow would not round-trip.
    /// - `runs.parent_run_id`, `runs.depth` — the Send to Flow lineage ADR 0006 bounds (`Run.parentRunID`,
    ///   `Run.depth`). Not a foreign key: a child run's history outlives its parent's pruning.
    /// - `action_executions.parent_execution_id`, `port` — the tree links of ADR 0023 §6, so the runs drawer
    ///   can rebuild the executed path (DESIGN §9). Not a foreign key, for the same reason.
    /// - `action_executions.action_slug` — the slug at the time of the run (`ActionExecution.actionSlug`);
    ///   slugs are renamable, so the current `actions.slug` is not a substitute.
    /// - `action_executions.action_type` — the action's type at the time of the run, which the runs drawer's
    ///   "action type" filter needs (PRD §11.8) without joining `actions`, whose rows may be gone.
    static let columns: [String] = [
        "ALTER TABLE flows ADD COLUMN return_action TEXT",
        "ALTER TABLE runs ADD COLUMN parent_run_id TEXT",
        "ALTER TABLE runs ADD COLUMN depth INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE action_executions ADD COLUMN parent_execution_id TEXT",
        "ALTER TABLE action_executions ADD COLUMN port TEXT",
        "ALTER TABLE action_executions ADD COLUMN action_slug TEXT",
        "ALTER TABLE action_executions ADD COLUMN action_type TEXT",
    ]

    /// Fills `action_slug` and `action_type` of executions written before v002 from the action that still
    /// exists, so older history keeps its labels. Rows whose action is gone stay `NULL`.
    static let backfillActionSlug = """
    UPDATE action_executions SET
        action_slug = (SELECT slug FROM actions WHERE actions.id = action_executions.action_id),
        action_type = (SELECT type FROM actions WHERE actions.id = action_executions.action_id)
    """

    // MARK: - Indexes

    /// Indexes for the runs drawer (PRD §11.8) and for retention (PRD §9.1).
    ///
    /// `runs(flow_id, started_at DESC)` is **not** added: v001's `idx_runs_flow_id_started_at` already
    /// serves "this Flow's runs, newest first" — SQLite walks an index backwards for `ORDER BY … DESC`
    /// without a sort step, which `RunRepositoryTests` asserts from the query plan.
    ///
    /// - `idx_runs_status_started_at` — the status filter, newest first; also `markInterruptedRuns`.
    /// - `idx_runs_started_at` — the unfiltered list newest first, the date filter and age-based pruning.
    /// - `idx_action_executions_run_id_started_at` — a run's executions in start order; it replaces
    ///   `idx_action_executions_run_id`, whose single column it leads with.
    static let indexes: [String] = [
        "CREATE INDEX idx_runs_status_started_at ON runs(status, started_at)",
        "CREATE INDEX idx_runs_started_at ON runs(started_at)",
        "DROP INDEX idx_action_executions_run_id",
        "CREATE INDEX idx_action_executions_run_id_started_at ON action_executions(run_id, started_at)",
    ]
}
