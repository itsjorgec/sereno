// v006_dashboards — the dashboards table (ADR 0031 §1) and per-table retention for user tables (ADR 0032 §3).
//
// Both statements are additive, so a database written by a v005 build migrates in place:
//
// - `dashboards` — one row per dashboard. `definition` is the JSON text of `{ grid, time_range, panels }`;
//   the typed model lives in FlowEngine and is decoded one layer up. An engine table (no `user_` prefix), so the
//   query guard refuses it. No version table: in-session undo and the export document are the history.
// - `meta_user_tables.retention_days` — days a user table keeps its rows; NULL keeps them forever, which is
//   what every existing table did before this migration.
import GRDB

/// SQL statements of migration `v006_dashboards` (ADR 0031 §1, ADR 0032 §3).
enum V006Dashboards {
    /// The statement text applied, in order, by ``SchemaMigrator/migrator``.
    static let statements: [String] = [
        """
        CREATE TABLE dashboards (
            id TEXT PRIMARY KEY,
            slug TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            description TEXT,
            definition TEXT NOT NULL CHECK (json_valid(definition)),
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        )
        """,
        "ALTER TABLE meta_user_tables ADD COLUMN retention_days INTEGER",
    ]
}
