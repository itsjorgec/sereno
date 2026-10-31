import FlowEngine
@testable import FlowStore
import Foundation
import Testing

/// Per-table retention (ADR 0032 §3, D-68; migration v006).
@Suite("UserTables retention")
struct UserTablesRetentionTests {
    /// A table `name` with one row per age in days, each `created_at` set to `now - age`.
    private func makeTable(_ name: String, ages: [Double], now: Date, in database: AppDatabase) async throws {
        let tables = database.userTables
        try await tables.createTable(name, columns: [])
        for age in ages {
            let id = try await tables.insert(["age": .number(age)], into: name)
            let stamp = StoreTimestamp.string(from: now.addingTimeInterval(-age * 86400))
            try await database.write { db in
                try db.execute(
                    sql: "UPDATE \(UserTables.physicalName(of: name).quoted) SET created_at = ? WHERE id = ?",
                    arguments: [stamp, id]
                )
            }
        }
    }

    @Test("set and get: nil by default, a value, back to nil")
    func setGet() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("humidity", columns: [])
        #expect(try await tables.retentionDays(table: "humidity") == nil)
        try await tables.setRetentionDays(table: "humidity", days: 90)
        #expect(try await tables.retentionDays(table: "humidity") == 90)
        #expect(try await tables.retentionDaysByTable() == ["humidity": 90])
        try await tables.setRetentionDays(table: "humidity", days: nil)
        #expect(try await tables.retentionDays(table: "humidity") == nil)
        #expect(try await tables.retentionDaysByTable().isEmpty)
    }

    @Test("set refuses days below 1 and unknown tables")
    func setRefuses() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("humidity", columns: [])
        await #expect(throws: UserTableRetentionError.invalidDays(0)) {
            try await tables.setRetentionDays(table: "humidity", days: 0)
        }
        await #expect(throws: UserTableError.tableNotFound("nope")) {
            try await tables.setRetentionDays(table: "nope", days: 30)
        }
    }

    @Test("set works on a table that has no metadata row")
    func setWithoutMetaRow() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("legacy", columns: [])
        try await database.write { db in
            try db.execute(sql: "DELETE FROM meta_user_tables WHERE \"table\" = 'legacy'")
        }
        try await database.userTables.setRetentionDays(table: "legacy", days: 7)
        #expect(try await database.userTables.retentionDays(table: "legacy") == 7)
    }

    @Test("applyRetention deletes only rows older than the cutoff, skips NULL, and counts per table")
    func apply() async throws {
        let database = try AppDatabase.inMemory()
        let now = instant()
        try await makeTable("humidity", ages: [0, 1, 29, 31, 400], now: now, in: database)
        try await makeTable("energy", ages: [5, 10], now: now, in: database)
        try await makeTable("forever", ages: [1, 1000], now: now, in: database)
        let tables = database.userTables
        try await tables.setRetentionDays(table: "humidity", days: 30)
        try await tables.setRetentionDays(table: "energy", days: 365)

        let deleted = try await tables.applyRetention(now: now)
        #expect(deleted == ["humidity": 2, "energy": 0])
        let ages = { (name: String) in
            try await tables.query(sql: "SELECT json_extract(data, '$.age') FROM user_\(name) ORDER BY id")
                .rows.map { $0[0] }
        }
        #expect(try await ages("humidity") == [0, 1, 29])
        #expect(try await ages("energy") == [5, 10])
        #expect(try await ages("forever") == [1, 1000])
        #expect(try await tables.applyRetention(now: now) == ["humidity": 0, "energy": 0])
    }

    @Test("applyRetention with no retention set deletes nothing")
    func applyNothing() async throws {
        let database = try AppDatabase.inMemory()
        try await makeTable("forever", ages: [1, 1000], now: instant(), in: database)
        #expect(try await database.userTables.applyRetention(now: instant()).isEmpty)
        #expect(try await database.userTables.listTables().first?.rowCount == 2)
    }
}
