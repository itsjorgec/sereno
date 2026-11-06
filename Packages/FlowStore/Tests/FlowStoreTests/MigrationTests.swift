@testable import FlowStore
import GRDB
import Testing

@Suite("Migrations v001 through v008")
struct MigrationTests {
    /// Every PRD §9.1 table with its columns, in declaration order; v002 appends to three of them and v003 to
    /// `credentials`; v005 to `devices_cache` and `device_state_log`. v006 adds `dashboards` (ADR 0031 §1);
    /// v007 appends `capability_names` to `devices_cache` (D-71).
    static let expectedTables: [(name: String, columns: [String])] = [
        ("flows", [
            "id", "slug", "name", "description", "enabled", "version", "created_at", "updated_at", "tags",
            "return_action",
        ]),
        ("actions", [
            "id", "flow_id", "slug", "type", "name", "config", "position_x", "position_y", "notes", "enabled",
        ]),
        ("edges", ["id", "flow_id", "from_action_id", "from_port", "to_action_id"]),
        ("flow_versions", ["id", "flow_id", "version", "snapshot", "saved_at"]),
        ("runs", [
            "id", "flow_id", "flow_version", "trigger_action_id", "status", "started_at", "finished_at", "error",
            "parent_run_id", "depth",
        ]),
        ("action_executions", [
            "id", "run_id", "action_id", "status", "input", "output", "error", "started_at", "finished_at",
            "attempt", "parent_execution_id", "port", "action_slug", "action_type",
        ]),
        ("devices_cache", [
            "id", "backend", "name", "room", "type", "capabilities", "last_seen", "reachable", "removed_at",
            "capability_names",
        ]),
        ("device_state_log", ["id", "device_id", "capability", "value", "observed_at", "previous", "kind"]),
        ("credentials", ["name", "keychain_ref", "kind", "created_at", "last_used_at", "note"]),
        ("settings", ["key", "value"]),
        ("dashboards", ["id", "slug", "name", "description", "definition", "created_at", "updated_at"]),
    ]

    @Test("creates all eleven engine tables with the PRD §9.1 columns in order", arguments: expectedTables)
    func tableColumns(table: (name: String, columns: [String])) async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.read { db -> [String] in
            let rows = try Row.fetchAll(db, sql: "PRAGMA table_info(\(table.name))")
            return rows.compactMap { $0["name"] as String? }
        }
        #expect(columns == table.columns)
    }

    @Test("creates exactly the eleven engine tables and the two user-table metadata tables, no more")
    func tableSet() async throws {
        let database = try AppDatabase.inMemory()
        let names = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name <> 'grdb_migrations'
            ORDER BY name
            """)
        }
        #expect(names == (Self.expectedTables.map(\.name) + ["meta_user_tables", "meta_user_table_columns"]).sorted())
    }

    @Test("meta_user_tables gains retention_days in v006 (ADR 0032 §3)")
    func userTableMetadataColumns() async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(meta_user_tables)").map { $0["name"] as String }
        }
        #expect(columns == ["table", "created_at", "retention_days"])
    }

    @Test("creates the indexes the run and device queries depend on")
    func indexes() async throws {
        let database = try AppDatabase.inMemory()
        let names = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type = 'index' AND sql IS NOT NULL ORDER BY name
            """)
        }
        #expect(names == [
            "idx_action_executions_run_id_started_at",
            "idx_device_state_log_device_id_observed_at",
            "idx_device_state_log_device_kind_capability_observed_at",
            "idx_device_state_log_observed_at",
            "idx_edges_flow_id",
            "idx_edges_from_action_id",
            "idx_edges_to_action_id",
            "idx_runs_flow_id_started_at",
            "idx_runs_started_at",
            "idx_runs_status_started_at",
        ])
    }

    @Test("unique constraints from PRD §9.1 are enforced")
    func uniqueConstraints() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Fixtures.insertFlowWithOneAction(db)
        }
        await #expect(throws: DatabaseError.self, "flows.slug is UNIQUE") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO flows (id, slug, name, created_at, updated_at)
                VALUES ('flow-2', 'morning', 'Duplicate', '2026-09-28T10:00:00.000Z', '2026-09-28T10:00:00.000Z')
                """)
            }
        }
        await #expect(throws: DatabaseError.self, "UNIQUE(flow_id, slug) on actions") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO actions (id, flow_id, slug, type, name)
                VALUES ('action-2', 'flow-1', 'trigger', 'schedule', 'Clash')
                """)
            }
        }
    }

    @Test("UNIQUE(flow_id, version) is enforced on flow_versions")
    func flowVersionUniqueness() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: """
            INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
            VALUES ('flow-1', 1, '{}', '2026-09-28T10:00:00.000Z')
            """)
        }
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
                VALUES ('flow-1', 1, '{}', '2026-09-28T10:01:00.000Z')
                """)
            }
        }
    }

    @Test("migration identifiers parse into version numbers")
    func identifierParsing() {
        #expect(SchemaMigrator.version(ofIdentifier: "v001_engine_tables") == 1)
        #expect(SchemaMigrator.version(ofIdentifier: "v042_something") == 42)
        #expect(SchemaMigrator.version(ofIdentifier: "engine_tables") == nil)
        #expect(SchemaMigrator.version(ofIdentifier: "v_engine") == nil)
    }

    @Test("the migrator never erases a user's database on schema change (PRD §9.2)")
    func neverErases() {
        #expect(SchemaMigrator.migrator.eraseDatabaseOnSchemaChange == false)
        #expect(SchemaMigrator.migrator.migrations == [
            "v001_engine_tables",
            "v002_run_tree",
            "v003_credential_metadata",
            "v004_user_table_metadata",
            "v005_device_log",
            "v006_dashboards",
            "v007_capability_names",
            "v008_device_log_last_change",
        ])
    }
}
