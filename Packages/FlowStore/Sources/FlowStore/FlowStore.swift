// FlowStore — SQLite access, migrations, Store-action user tables, event history (PRD §9, ADR 0002/0014).
import FlowEngine
import GRDB

/// Package-level facts about the store (PRD §9).
public enum FlowStore {
    /// Schema version applied by the newest migration in `Migrations/` (PRD §9.2).
    ///
    /// Compare against ``AppDatabase/schemaVersion()`` to see whether an open database is at head.
    public static let schemaVersion = SchemaMigrator.latestVersion
}
