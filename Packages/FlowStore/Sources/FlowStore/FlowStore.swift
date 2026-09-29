// FlowStore — SQLite access, migrations, Store-action user tables, event history (PRD §9, ADR 0002/0014).
import FlowEngine
import GRDB

public enum FlowStore {
    /// Schema version applied by the newest migration in `Migrations/`.
    public static let schemaVersion = 0
}
