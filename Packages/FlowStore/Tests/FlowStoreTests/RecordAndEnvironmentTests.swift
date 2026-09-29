import FlowEngine
@testable import FlowStore
import GRDB
import Testing

/// Ergonomics of GRDB `Codable` records over a JSON column — ADR 0014 spike (e).
@Suite("Setting record")
struct SettingRecordTests {
    @Test("a Codable record round-trips a JSON object through the value column")
    func objectRoundTrip() async throws {
        let database = try AppDatabase.inMemory()
        let setting = Setting(key: "retention", value: ["days": 30, "max_bytes": 524_288_000])
        try await database.write { db in
            try setting.insert(db)
        }
        let loaded = try await database.read { db in
            try Setting.fetchOne(db, key: "retention")
        }
        #expect(loaded == setting)
    }

    @Test("scalar and null JSON values round-trip too", arguments: [
        JSONValue.number(30),
        .string("dark"),
        .bool(true),
        .null,
        .array([1, "two", false]),
    ])
    func scalarRoundTrip(value: JSONValue) async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Setting(key: "k", value: value).insert(db)
        }
        let loaded = try await database.read { db in
            try Setting.fetchOne(db, key: "k")
        }
        #expect(loaded?.value == value)
    }

    @Test("the stored text is compact, key-sorted JSON that json_valid accepts")
    func storedTextIsCanonical() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Setting(key: "theme", value: ["mode": "dark", "accent": "blue"]).insert(db)
        }
        let (text, valid) = try await database.read { db -> (String?, Int?) in
            (
                try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = 'theme'"),
                try Int.fetchOne(db, sql: "SELECT json_valid(value) FROM settings WHERE key = 'theme'")
            )
        }
        #expect(text == #"{"accent":"blue","mode":"dark"}"#)
        #expect(valid == 1)
    }

    @Test("save() upserts, so settings are write-through")
    func saveUpserts() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Setting(key: "theme", value: "light").save(db)
            try Setting(key: "theme", value: "dark").save(db)
        }
        let (count, value) = try await database.read { db -> (Int?, JSONValue?) in
            (
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM settings"),
                try Setting.fetchOne(db, key: "theme")?.value
            )
        }
        #expect(count == 1)
        #expect(value == .string("dark"))
    }
}

/// Facts about the SQLite the app actually links against — ADR 0014 spike (a), (b), (c).
@Suite("SQLite environment")
struct SQLiteEnvironmentTests {
    @Test("records the linked SQLite version")
    func sqliteVersion() async throws {
        let database = try AppDatabase.inMemory()
        let version = try await database.read { db in
            try String.fetchOne(db, sql: "SELECT sqlite_version()")
        }
        let reported = try #require(version)
        print("sqlite_version() = \(reported)")
        // JSON1 (json_valid/json_extract) and generated columns both need 3.31+.
        #expect(reported.compare("3.31", options: .numeric) != .orderedAscending)
    }

    @Test("foreign key enforcement is on")
    func foreignKeysOn() async throws {
        let database = try AppDatabase.inMemory()
        let enabled = try await database.read { db in
            try Int.fetchOne(db, sql: "PRAGMA foreign_keys")
        }
        #expect(enabled == 1)
    }

    @Test("dbstat is available, so the Data tab can report table size")
    func dbstatAvailable() async throws {
        try await withTemporaryDatabase { database in
            try await database.userTables.createTable("readings", columns: [
                DeclaredColumn(name: "temperature_c", type: .number),
            ])
            try await database.userTables.insert(["temperature_c": 21.5], into: "readings")
            let info = try #require(try await database.userTables.listTables().first)
            let size = try #require(info.sizeBytes, "dbstat is unavailable in this SQLite build")
            print("user_readings sizeBytes = \(size)")
            #expect(size > 0)
        }
    }
}

/// A stand-in for FlowEngine's per-Flow actor (PRD §5.3): an actor that owns an ``AppDatabase`` and both
/// reads and writes through it. It compiles under Swift 6 language mode with no `@unchecked Sendable`,
/// no `nonisolated(unsafe)` and no other escape hatch — ADR 0014 spike (d).
private actor FlowRunnerStub {
    private let database: AppDatabase

    init(database: AppDatabase) {
        self.database = database
    }

    func record(_ key: String, value: JSONValue) async throws {
        try await database.write { db in
            try Setting(key: key, value: value).save(db)
        }
    }

    func settingCount() async throws -> Int {
        try await database.read { db in
            try Setting.fetchCount(db)
        }
    }
}

@Suite("Swift 6 concurrency")
struct ConcurrencyTests {
    @Test("an actor can own an AppDatabase and write through it concurrently")
    func actorOwnedDatabase() async throws {
        try await withTemporaryDatabase { database in
            let runner = FlowRunnerStub(database: database)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for index in 0 ..< 16 {
                    group.addTask {
                        try await runner.record("key-\(index)", value: .number(Double(index)))
                    }
                }
                try await group.waitForAll()
            }
            #expect(try await runner.settingCount() == 16)
        }
    }

    @Test("AppDatabase is Sendable and crosses isolation without a copy")
    func databaseIsSendable() async throws {
        let database = try AppDatabase.inMemory()
        let sendableCheck: any Sendable = database
        #expect(sendableCheck is AppDatabase)
        let version = try await Task.detached { try await database.schemaVersion() }.value
        #expect(version == FlowStore.schemaVersion)
    }
}
