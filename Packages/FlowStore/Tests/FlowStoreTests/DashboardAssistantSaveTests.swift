@testable import FlowStore
import Foundation
import GRDB
import Testing

/// `DashboardRepository.saveFromAssistant` and `DashboardRecord.isAssistantDraft` (ADR 0044 §4, migration v015):
/// an assistant replaces only its own dashboard, and only until someone saves it in the app.
@Suite("Dashboard repository: assistant saves (ADR 0044 §4)")
struct DashboardAssistantSaveTests {
    private func record(_ id: String, slug: String, name: String = "Panel set") -> DashboardRecord {
        DashboardRecord(
            id: id, slug: slug, name: name, definition: DashboardRepositoryTests.definition,
            createdAt: instant(), updatedAt: instant()
        )
    }

    @Test("a create is an assistant draft; an app save of the same row clears it for good")
    func createThenAppSave() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DashboardRepository(database: database)
        let saved = try await repository.saveFromAssistant(record("a", slug: "energy"), replacing: nil, at: instant(10))
        #expect(saved.isAssistantDraft)
        #expect(try await repository.load(slug: "energy")?.isAssistantDraft == true)
        let (assistantStamp, updatedStamp) = try await database.read { db -> (String?, String?) in
            let row = try Row.fetchOne(db, sql: "SELECT updated_at, mcp_saved_at FROM dashboards WHERE id = 'a'")
            return (row?["mcp_saved_at"], row?["updated_at"])
        }
        #expect(assistantStamp != nil)
        #expect(assistantStamp == updatedStamp)

        var edited = try #require(try await repository.load(slug: "energy"))
        edited.name = "Energy (mine)"
        let appSaved = try await repository.save(edited, at: instant(20))
        #expect(!appSaved.isAssistantDraft)
        #expect(try await repository.load(slug: "energy")?.isAssistantDraft == false)
        await #expect(throws: AssistantDashboardSaveError.notAssistantDraft("energy")) {
            try await repository.saveFromAssistant(record("b", slug: "energy"), replacing: "energy", at: instant(30))
        }
        #expect(try await repository.load(slug: "energy")?.name == "Energy (mine)")
    }

    @Test("a replace keeps the stored id and created date and may move to a free slug")
    func replaceOwnDraft() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        try await repository.saveFromAssistant(record("a", slug: "energy"), replacing: nil, at: instant(10))
        let replaced = try await repository.saveFromAssistant(
            record("ignored", slug: "power", name: "Power"), replacing: "energy", at: instant(20)
        )
        #expect(replaced.id == "a")
        #expect(replaced.createdAt == instant())
        #expect(replaced.updatedAt == instant(20))
        #expect(try await repository.load(slug: "energy") == nil)
        let loaded = try #require(try await repository.load(slug: "power"))
        #expect(loaded == replaced)
        #expect(try await repository.list().count == 1)
    }

    @Test("the user's dashboard is never replaced, a missing one is reported, a taken slug or id is refused")
    func refusals() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        try await repository.save(record("u", slug: "home"), at: instant(5))
        try await repository.saveFromAssistant(record("a", slug: "energy"), replacing: nil, at: instant(10))
        await #expect(throws: AssistantDashboardSaveError.notAssistantDraft("home")) {
            try await repository.saveFromAssistant(record("x", slug: "home"), replacing: "home")
        }
        await #expect(throws: AssistantDashboardSaveError.notFound("nope")) {
            try await repository.saveFromAssistant(record("x", slug: "nope"), replacing: "nope")
        }
        await #expect(throws: DashboardRepositoryError.slugTaken("home")) {
            try await repository.saveFromAssistant(record("x", slug: "home"), replacing: nil)
        }
        await #expect(throws: DashboardRepositoryError.slugTaken("home")) {
            try await repository.saveFromAssistant(record("x", slug: "home"), replacing: "energy")
        }
        await #expect(throws: AssistantDashboardSaveError.idTaken) {
            try await repository.saveFromAssistant(record("u", slug: "fresh"), replacing: nil)
        }
        #expect(try await repository.load(slug: "home")?.id == "u")
        #expect(try await repository.load(slug: "home")?.isAssistantDraft == false)
        #expect(try await repository.load(slug: "energy")?.isAssistantDraft == true)
    }

    @Test("v014 → v015: the frozen v14 dump still matches, and rows written before v015 are the user's")
    func upgradeFromV14() async throws {
        let queue = try SchemaFixtureTests.database(upTo: "v014_command_approvals")
        let dump = try await queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v14"))
        try await queue.write { db in
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, definition, created_at, updated_at)
            VALUES ('d1', 'home', 'Home', '{}', '2026-09-28T10:00:00.000Z', '2026-09-28T10:00:00.000Z')
            """)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let repository = DashboardRepository(database: AppDatabase(writer: queue))
        #expect(try await repository.load(slug: "home")?.isAssistantDraft == false)
    }
}
