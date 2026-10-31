@testable import FlowStore
import Foundation
import GRDB
import Testing

/// `DashboardRepository` (ADR 0031 §1): record-level list, load, save (upsert by id) and delete.
@Suite("Dashboard repository")
struct DashboardRepositoryTests {
    static let definition = #"{"grid":{"columns":12},"panels":[]}"#

    private func record(_ id: String, slug: String, name: String, created: Date = instant()) -> DashboardRecord {
        DashboardRecord(
            id: id, slug: slug, name: name, description: "about \(name)", definition: Self.definition,
            createdAt: created, updatedAt: created
        )
    }

    @Test("save inserts, load and list read it back, list orders by name")
    func saveLoadList() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        let home = try await repository.save(record("id-1", slug: "home", name: "home"), at: instant(10))
        try await repository.save(record("id-2", slug: "attic", name: "Attic"), at: instant(20))
        #expect(home.createdAt == instant())
        #expect(home.updatedAt == instant(10))
        #expect(try await repository.load(slug: "home") == home)
        #expect(try await repository.load(slug: "missing") == nil)
        #expect(try await repository.list().map(\.slug) == ["attic", "home"])
    }

    @Test("save updates by id: createdAt kept, updatedAt from the repository, slug may change")
    func saveUpdates() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        try await repository.save(record("id-1", slug: "home", name: "Home"), at: instant(10))
        var changed = record("id-1", slug: "house", name: "House", created: instant(999))
        changed.definition = #"{"grid":{"columns":12},"panels":[{"id":"p"}]}"#
        changed.description = nil
        let saved = try await repository.save(changed, at: instant(30))
        #expect(saved.createdAt == instant())
        #expect(saved.updatedAt == instant(30))
        #expect(try await repository.load(slug: "home") == nil)
        let loaded = try #require(try await repository.load(slug: "house"))
        #expect(loaded == saved)
        #expect(loaded.description == nil)
        #expect(loaded.definition == changed.definition)
        #expect(try await repository.list().count == 1)
    }

    @Test("a slug used by another dashboard is refused")
    func slugUnique() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        try await repository.save(record("id-1", slug: "home", name: "Home"))
        await #expect(throws: DashboardRepositoryError.slugTaken("home")) {
            try await repository.save(record("id-2", slug: "home", name: "Other"))
        }
        #expect(try await repository.list().map(\.id) == ["id-1"])
    }

    @Test("the table enforces slug UNIQUE and valid JSON on its own")
    func tableConstraints() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DashboardRepository(database: database)
        try await repository.save(record("id-1", slug: "home", name: "Home"))
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO dashboards (id, slug, name, definition, created_at, updated_at)
                VALUES ('id-2', 'home', 'Dup', '{}', 'x', 'x')
                """)
            }
        }
        var broken = record("id-3", slug: "broken", name: "Broken")
        broken.definition = "{not json"
        await #expect(throws: DatabaseError.self) {
            try await repository.save(broken)
        }
    }

    @Test("delete removes by slug and reports whether a row went")
    func delete() async throws {
        let repository = try DashboardRepository(database: AppDatabase.inMemory())
        try await repository.save(record("id-1", slug: "home", name: "Home"))
        #expect(try await repository.delete(slug: "home"))
        #expect(try await repository.delete(slug: "home") == false)
        #expect(try await repository.list().isEmpty)
    }
}
