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

    @Test("a freshly migrated database matches the committed schema-v2.sql dump")
    func schemaMatchesFixture() async throws {
        let database = try AppDatabase.inMemory()
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v2")), "Schema drifted from the fixture. If intended, update it.")
    }

    @Test("a database migrated up to v001 still matches the frozen schema-v1.sql dump")
    func v1MatchesFrozenFixture() throws {
        let queue = try Self.database(upTo: "v001_engine_tables")
        let dump = try queue.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v1")))
    }

    @Test("v001 → v002 applies to a database created at v001, and its rows survive (PRD §9.2)")
    func upgradeFromV1() async throws {
        let queue = try Self.database(upTo: "v001_engine_tables")
        try await queue.write { db in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: """
            INSERT INTO action_executions (id, run_id, action_id, status, input, started_at)
            VALUES ('exec-1', 'run-1', 'action-1', 'succeeded', '{"a":1}', '2026-09-28T10:00:00.000Z')
            """)
        }
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 1)

        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 2)
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(try dump == (Self.fixture("schema-v2")))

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

    @Test("the dump excludes implicit indexes, which have no SQL text")
    func dumpExcludesImplicitIndexes() async throws {
        let database = try AppDatabase.inMemory()
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(dump.contains("sqlite_autoindex") == false)
        #expect(dump.contains("CREATE TABLE flows"))
        #expect(dump.contains("CREATE INDEX idx_runs_flow_id_started_at"))
    }
}
