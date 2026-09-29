import Foundation
@testable import FlowStore
import GRDB
import Testing

/// Locks migration `v001` down: any change to it must show up as a reviewed diff in `schema-v1.sql` (PRD §9.2).
@Suite("Schema fixture")
struct SchemaFixtureTests {
    @Test("a freshly migrated database matches the committed schema-v1.sql dump")
    func schemaMatchesFixture() async throws {
        let database = try AppDatabase.inMemory()
        let dump = try await database.read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        let url = try #require(
            Bundle.module.url(forResource: "schema-v1", withExtension: "sql", subdirectory: "Fixtures"),
            "Fixtures/schema-v1.sql is missing from the test bundle"
        )
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(dump == expected, "Schema drifted from the fixture. If the change is intended, update it.")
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
