@testable import FlowStore
import Foundation
import GRDB
import Testing

/// `CapabilityAliasRepository` (ADR 0037 §5): record-level list, load, upsert, remove and replace-all.
@Suite("Capability alias repository")
struct CapabilityAliasRepositoryTests {
    static let eve = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let other = "E863F10A-079E-48FF-8F27-9C2605A29F52"
    static let labels = #"{"2":"Heavy","1":"Light","0":"Off"}"#

    private func record(
        _ characteristic: String = eve, name: String = "Consumption", created: Date = instant()
    ) -> CapabilityAliasRecord {
        CapabilityAliasRecord(
            characteristic: characteristic, name: name, unit: "W", kind: .number,
            numberMin: 0, numberMax: 3680, numberStep: 0.1, createdAt: created, updatedAt: created
        )
    }

    @Test("every column round trips, Number and List and treat_as alike")
    func roundTrip() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        let number = try await repository.upsert(record(), at: instant(5))
        var list = CapabilityAliasRecord(
            characteristic: Self.other, name: "Load", kind: .list, listValues: Self.labels, hidden: true,
            createdAt: instant(), updatedAt: instant()
        )
        list = try await repository.upsert(list, at: instant(6))
        var toggle = CapabilityAliasRecord(
            characteristic: "11111111-0000-0000-0000-000000000001", name: "Child lock", kind: .toggle,
            treatAs: "lock_physical_controls", writable: true, createdAt: instant(), updatedAt: instant()
        )
        toggle = try await repository.upsert(toggle, at: instant(7))
        #expect(try await repository.load(characteristic: Self.eve) == number)
        #expect(try await repository.load(characteristic: Self.other) == list)
        #expect(try await repository.list() == [toggle, number, list]) // by name: Child lock, Consumption, Load
        #expect(number.numberStep == 0.1)
        #expect(list.listValues == Self.labels, "the display order of the list survives as written")
        #expect(list.hidden)
        #expect(toggle.treatAs == "lock_physical_controls")
    }

    @Test("the characteristic is stored upper-cased and found in any case")
    func upperCased() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        let saved = try await repository.upsert(record(Self.eve.lowercased()))
        #expect(saved.characteristic == Self.eve)
        #expect(try await repository.load(characteristic: Self.eve.lowercased())?.characteristic == Self.eve)
    }

    @Test("Writable and Hidden default to 0 in the table, and a record defaults to off")
    func writableDefault() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try db.execute(sql: """
            INSERT INTO capability_aliases (characteristic, name, kind, created_at, updated_at)
            VALUES ('AAAA', 'Bare', 'text', '2026-09-30T00:00:00.000Z', '2026-09-30T00:00:00.000Z')
            """)
        }
        let repository = CapabilityAliasRepository(database: database)
        let bare = try #require(await repository.load(characteristic: "aaaa"))
        #expect(bare.writable == false)
        #expect(bare.hidden == false)
        #expect(CapabilityAliasRecord(characteristic: "X", name: "x", kind: .text).writable == false)
        let raw = try await database.read { db in
            try Int.fetchAll(db, sql: "SELECT writable FROM capability_aliases")
                + Int.fetchAll(db, sql: "SELECT hidden FROM capability_aliases")
        }
        #expect(raw == [0, 0])
    }

    @Test("upsert keeps createdAt, takes updatedAt from the repository and replaces every field")
    func upsertUpdates() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        try await repository.upsert(record(), at: instant(10))
        var changed = record(name: "Power", created: instant(999))
        changed.unit = nil
        changed.writable = true
        let saved = try await repository.upsert(changed, at: instant(30))
        #expect(saved.createdAt == instant())
        #expect(saved.updatedAt == instant(30))
        #expect(saved.unit == nil)
        #expect(try await repository.list() == [saved])
    }

    @Test("a name another characteristic already has is refused, ignoring case")
    func nameTaken() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        try await repository.upsert(record())
        await #expect(throws: CapabilityAliasRepositoryError.nameTaken("CONSUMPTION")) {
            try await repository.upsert(record(Self.other, name: "CONSUMPTION"))
        }
        #expect(try await repository.list().count == 1)
        try await repository.upsert(record(name: "consumption"), at: instant(1)) // the same row may rename itself
    }

    @Test("a stored list that is not JSON is refused by the table")
    func listIsJson() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        var bad = record()
        bad.kind = .list
        bad.listValues = "{not json"
        await #expect(throws: DatabaseError.self) { try await repository.upsert(bad) }
    }

    @Test("remove deletes one alias and says whether it did")
    func remove() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        try await repository.upsert(record())
        #expect(try await repository.remove(characteristic: Self.eve.lowercased()))
        #expect(try await repository.remove(characteristic: Self.eve) == false)
        #expect(try await repository.list().isEmpty)
    }

    @Test("replaceAll swaps the whole table in one transaction and keeps each row's dates")
    func replaceAll() async throws {
        let repository = try CapabilityAliasRepository(database: AppDatabase.inMemory())
        try await repository.upsert(record())
        let restored = [record(Self.other, name: "Load", created: instant(50))]
        let stored = try await repository.replaceAll(with: restored)
        #expect(stored == restored)
        #expect(try await repository.list() == restored)
        // A clash inside the restored set stores nothing: the earlier content stays.
        await #expect(throws: CapabilityAliasRepositoryError.nameTaken("load")) {
            try await repository.replaceAll(with: [record(name: "Load"), record(Self.other, name: "load")])
        }
        #expect(try await repository.list() == restored)
    }

    @Test("the Data query guard refuses capability_aliases by name")
    func queryGuard() async throws {
        let database = try AppDatabase.inMemory()
        try await CapabilityAliasRepository(database: database).upsert(record())
        do {
            _ = try await database.userTables.query(sql: "SELECT * FROM capability_aliases")
            Issue.record("expected the query to be refused")
        } catch let error as QueryError {
            #expect(error.kind == .forbiddenTable("capability_aliases"))
        }
    }
}
