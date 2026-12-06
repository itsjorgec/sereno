@testable import FlowStore
import Foundation
import GRDB
import Testing

/// Locks the numbered migrations down: any change to one must show up as a reviewed diff in its
/// `schema-v<N>.sql` dump (PRD §9.2).
@Suite("Schema fixture")
struct SchemaFixtureTests {
    static func fixture(_ name: String) throws -> String {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "sql", subdirectory: "Fixtures"),
            "Fixtures/\(name).sql is missing from the test bundle"
        )
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// An in-memory database migrated only up to `migration`.
    static func database(upTo migration: String) throws -> DatabaseQueue {
        let queue = try DatabaseQueue(configuration: AppDatabase.makeConfiguration(isFileDatabase: false))
        try SchemaMigrator.migrator.migrate(queue, upTo: migration)
        return queue
    }

    @Test("a freshly migrated database matches the committed schema-v14.sql dump")
    func schemaMatchesFixture() async throws {
        let database = try AppDatabase.inMemory()
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v14")), "Schema drifted from the fixture. If intended, update it.")
    }

    @Test("a database migrated up to v001 still matches the frozen schema-v1.sql dump")
    func v1MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v001_engine_tables")
        let dump = try queue.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v1")))
    }

    @Test("v001 → head applies to a database created at v001, and its rows survive (PRD §9.2)")
    func upgradeFromV1() async throws {
        let queue = try Self.database(upTo: "v001_engine_tables")
        try await queue.write { db in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: "INSERT INTO credentials (name, keychain_ref) VALUES ('legacy', NULL)")
            try db.execute(sql: """
            INSERT INTO action_executions (id, run_id, action_id, status, input, started_at)
            VALUES ('exec-1', 'run-1', 'action-1', 'succeeded', '{"a":1}', '2026-09-28T10:00:00.000Z')
            """)
        }
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 1)

        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v14")))

        #expect(try await CredentialRepository(database: database).all().map(\.name) == ["legacy"])
        let execution = try await database.read { db -> [String?] in
            let row = try Row.fetchOne(db, sql: """
            SELECT input, action_slug, action_type, parent_execution_id, port FROM action_executions
            """)
            return ["input", "action_slug", "action_type", "parent_execution_id", "port"].map { row?[$0] }
        }
        #expect(execution[0] == #"{"a":1}"#)
        #expect(execution[1] == "trigger", "v002 backfills the slug from actions")
        #expect(execution[2] == "schedule", "v002 backfills the type from actions")
        #expect(execution[3] == nil)
        #expect(execution[4] == nil)
        let run = try await database.read { db -> (Int?, String?) in
            let row = try Row.fetchOne(db, sql: "SELECT depth, parent_run_id FROM runs WHERE id = 'run-1'")
            return (row?["depth"], row?["parent_run_id"])
        }
        #expect(run.0 == 0)
        #expect(run.1 == nil)
    }

    @Test("v002 → v003 keeps credential rows and defaults the new columns (ADR 0026 §5)")
    func upgradeFromV2() async throws {
        let queue = try Self.database(upTo: "v002_run_tree")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v2")))
        try await queue.write { db in
            try db.execute(sql: "INSERT INTO credentials (name, keychain_ref) VALUES ('owm_key', x'0102')")
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v14")))
        let record = try #require(await CredentialRepository(database: database).credential(named: "owm_key"))
        #expect(record.keychainRef == Data([1, 2]))
        #expect(record.kind == .custom)
        #expect(record.createdAt == nil)
        #expect(record.lastUsedAt == nil)
        #expect(record.note == nil)
    }

    @Test("a database migrated up to v003 still matches the frozen schema-v3.sql dump")
    func v3MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v003_credential_metadata")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v3")))
    }

    @Test("v003 → v004 backfills metadata for existing user tables (PRD §9.3)")
    func upgradeFromV3() async throws {
        let queue = try Self.database(upTo: "v003_credential_metadata")
        try await queue.write { db in
            try db.execute(sql: """
            CREATE TABLE user_readings (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                data TEXT NOT NULL CHECK (json_valid(data)),
                created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
                temp REAL GENERATED ALWAYS AS (json_extract(data, '$.temp')) VIRTUAL,
                seen_at TEXT GENERATED ALWAYS AS (json_extract(data, '$.seen_at')) VIRTUAL,
                ok INTEGER GENERATED ALWAYS AS (json_extract(data, '$.ok')) VIRTUAL
            )
            """)
            try db.execute(sql: """
            CREATE TABLE user_plain (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                data TEXT NOT NULL, created_at TEXT NOT NULL, updated_at TEXT NOT NULL
            )
            """)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        let rows = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT \"table\", name, type FROM meta_user_table_columns ORDER BY rowid")
                .map { [$0["table"] as String, $0["name"] as String, $0["type"] as String] }
        }
        #expect(rows == [
            ["readings", "temp", "number"],
            ["readings", "seen_at", "text"],
            ["readings", "ok", "boolean"],
        ])
        let tables = try await database.userTables.listTables()
        #expect(tables.map(\.name) == ["plain", "readings"])
        #expect(tables.allSatisfy { $0.createdAt != nil })
        #expect(tables[1].declaredColumns.map(\.name) == ["temp", "seen_at", "ok"])
    }

    @Test("a database migrated up to v005 still matches the frozen schema-v5.sql dump")
    func v5MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v005_device_log")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v5")))
    }

    @Test("v005 → v006 keeps user tables and their metadata, retention defaults to NULL (ADR 0032 §3)")
    func upgradeFromV5() async throws {
        let queue = try Self.database(upTo: "v005_device_log")
        try await queue.write { db in
            try UserTables.createTable("humidity", columns: [DeclaredColumn(name: "value", type: .number)], db: db)
            try UserTables.insert(["value": 41.5], into: "humidity", db: db)
            try Fixtures.insertFlowWithOneAction(db)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        let tables = try await database.userTables.listTables()
        #expect(tables.map(\.name) == ["humidity"])
        #expect(tables.first?.rowCount == 1)
        #expect(tables.first?.declaredColumns == [DeclaredColumn(name: "value", type: .number)])
        #expect(try await database.userTables.retentionDays(table: "humidity") == nil)
        #expect(try await database.read { db in try String.fetchAll(db, sql: "SELECT name FROM flows") } == ["Morning"])
        #expect(try await DashboardRepository(database: database).list().isEmpty)
    }

    @Test("a database migrated up to v006 still matches the frozen schema-v6.sql dump")
    func v6MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v006_dashboards")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v6")))
    }

    @Test("v006 → v007 keeps cached devices and defaults capability_names to {} (D-71)")
    func upgradeFromV6() async throws {
        let queue = try Self.database(upTo: "v006_dashboards")
        try await queue.write { db in
            try db.execute(sql: """
            INSERT INTO devices_cache (id, backend, name, room, type, capabilities, last_seen, reachable, removed_at)
            VALUES ('lamp', 'homekit', 'Desk lamp', 'Office', 'light', '["on_off"]', '2026-10-01T08:00:00.000Z', 1,
                '2026-10-02T08:00:00.000Z')
            """)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v14")))
        let log = DeviceLogRepository(database: database)
        let lamp = try #require(try await log.devices(includingRemoved: true).first)
        #expect(lamp.name == "Desk lamp")
        #expect(lamp.capabilities == ["on_off"])
        #expect(lamp.capabilityNames.isEmpty)
        #expect(lamp.removedAt != nil)
        #expect(try await log.capabilityNames().isEmpty)
    }

    @Test("a database migrated up to v007 still matches the frozen schema-v7.sql dump")
    func v7MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v007_capability_names")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v7")))
    }

    @Test("v007 → v008 keeps the device log and indexes it for the last change per capability (D-85)")
    func upgradeFromV7() async throws {
        let queue = try Self.database(upTo: "v007_capability_names")
        try await queue.write { db in
            try db.execute(sql: """
            INSERT INTO device_state_log (device_id, capability, value, previous, kind, observed_at) VALUES
                ('lamp', 'on_off', 'true', 'false', 'state', '2026-10-01T08:00:00.000Z'),
                ('lamp', 'on_off', 'false', 'true', 'state', '2026-10-01T09:00:00.000Z'),
                ('lamp', 'reachable', 'false', NULL, 'reachability', '2026-10-01T10:00:00.000Z')
            """)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v14")))
        let log = DeviceLogRepository(database: database)
        #expect(try await log.stats().rows == 3)
        let changes = try await log.lastChanges(deviceID: "lamp")
        #expect(try changes == ["on_off": #require(StoreTimestamp.date(from: "2026-10-01T09:00:00.000Z"))])
    }

    @Test("a database migrated up to v008 still matches the frozen schema-v8.sql dump")
    func v8MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v008_device_log_last_change")
        #expect(try Self.fixtureDump(of: queue) == (Self.fixture("schema-v8")))
    }

    @Test("v008 → v009 changes no schema: the dump is v8's (ADR 0034 §7 rewrites data only)")
    func v9IsDataOnly() throws {
        #expect(try Self.fixture("schema-v9") == Self.fixture("schema-v8"))
    }

    private static func fixtureDump(of queue: DatabaseQueue) throws -> String {
        try queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
    }

    @Test("the dump excludes implicit indexes, which have no SQL text")
    func dumpExcludesImplicitIndexes() async throws {
        let database = try AppDatabase.inMemory()
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(dump.contains("sqlite_autoindex") == false)
        #expect(dump.contains("CREATE TABLE \"flows\""), "v013 rebuilt flows; SQLite quotes a renamed table's name")
        #expect(dump.contains("CREATE INDEX idx_runs_flow_id_started_at"))
    }
}
