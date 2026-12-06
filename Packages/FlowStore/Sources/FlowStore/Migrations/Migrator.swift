// Migrator — the numbered migrations that define Sereno's schema (PRD §9.2, ADR 0002).
import Foundation
import GRDB

/// The ordered list of schema migrations, applied at launch (PRD §9.2).
///
/// Migration identifiers are `v<NNN>_<name>` and are **append-only**: once a numbered migration has shipped,
/// its SQL is frozen and every later change is a new number. `eraseDatabaseOnSchemaChange` stays `false`
/// forever — the numbered migrations *are* the contract, and silently recreating a user's database would
/// destroy the sensor history that is the whole point of the store (PRD §2.3 goal 3).
public enum SchemaMigrator {
    /// The version of the newest migration in this build. Equal to ``FlowStore/schemaVersion``.
    public static let latestVersion = 15

    /// The migrator applied by ``AppDatabase/open(at:)`` and ``AppDatabase/inMemory()``.
    public static let migrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = false
        migrator.registerMigration("v001_engine_tables") { db in
            for statement in V001EngineTables.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v002_run_tree") { db in
            for statement in V002RunTree.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v003_credential_metadata") { db in
            for statement in V003CredentialMetadata.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v004_user_table_metadata") { db in
            for statement in V004UserTableMetadata.statements {
                try db.execute(sql: statement)
            }
            try V004UserTableMetadata.backfill(db, now: StoreTimestamp.string(from: Date()))
        }
        migrator.registerMigration("v005_device_log") { db in
            for statement in V005DeviceLog.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v006_dashboards") { db in
            for statement in V006Dashboards.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v007_capability_names") { db in
            for statement in V007CapabilityNames.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v008_device_log_last_change") { db in
            for statement in V008DeviceLogLastChange.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v009_capability_aliases") { db in
            try V009CapabilityAliases.migrate(db)
        }
        migrator.registerMigration("v010_flow_runs_views") { db in
            for statement in V010FlowRunsViews.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v011_custom_capability_aliases") { db in
            for statement in V011CustomCapabilityAliases.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v012_approvals") { db in
            for statement in V012Approvals.statements {
                try db.execute(sql: statement)
            }
            try V012Approvals.seed(db, now: StoreTimestamp.string(from: Date()))
        }
        migrator.registerMigration("v013_homes") { db in
            for statement in V013Homes.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v014_command_approvals") { db in
            for statement in V014CommandApprovals.statements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v015_dashboard_assistant_saves") { db in
            for statement in V015DashboardAssistantSaves.statements {
                try db.execute(sql: statement)
            }
        }
        return migrator
    }()

    /// The highest migration version recorded in GRDB's `grdb_migrations` ledger; `0` before any migration.
    ///
    /// - Parameter db: a database access, typically from ``AppDatabase/read(_:)``.
    public static func appliedVersion(_ db: Database) throws -> Int {
        try migrator.appliedMigrations(db).compactMap(version(ofIdentifier:)).max() ?? 0
    }

    /// Parses `v001_engine_tables` into `1`; `nil` for an identifier that does not follow the convention.
    static func version(ofIdentifier identifier: String) -> Int? {
        guard identifier.hasPrefix("v") else { return nil }
        let digits = identifier.dropFirst().prefix(while: \.isNumber)
        guard digits.isEmpty == false else { return nil }
        return Int(digits)
    }
}

// MARK: - Schema regression testing

public extension SchemaMigrator {
    /// The canonical schema dump used by the `schema-v<N>.sql` regression fixtures (PRD §9.2).
    ///
    /// Every `CREATE` statement SQLite has stored for this database, ordered deterministically, one per line
    /// group, each terminated by `;`. Implicit indexes created by `PRIMARY KEY`/`UNIQUE` have no SQL text and
    /// are therefore excluded, which is what makes the dump stable across SQLite versions.
    ///
    /// ## Fixture policy
    ///
    /// `Tests/FlowStoreTests/Fixtures/schema-v<N>.sql` holds this dump for a database migrated up to and
    /// including migration N, and `SchemaFixtureTests` re-derives and compares each one. Any edit to a
    /// numbered migration therefore shows up as a reviewed diff in a fixture rather than as silent drift;
    /// older dumps stay, frozen, as the record of each schema.
    ///
    /// `SchemaFixtureTests` also migrates a database only up to `v001`, writes rows into it, migrates it to
    /// head, and asserts the dump equals the newest fixture and the rows survived. Once a release has
    /// shipped, a binary fixture database (`Fixtures/app-v<N>.sqlite`, an *actual* file written by that
    /// release) joins it, opened through ``AppDatabase/open(at:)`` on a temporary copy. None exists yet
    /// because no release has shipped.
    static func canonicalSchemaDump(_ db: Database) throws -> String {
        let statements = try String.fetchAll(
            db,
            sql: "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY type, name"
        )
        return statements.map { $0 + ";\n" }.joined(separator: "\n")
    }
}
