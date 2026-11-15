import FlowEngine
@testable import FlowStore
import GRDB
import Testing

@Suite("UserTables")
struct UserTablesTests {
    /// `readings` with a declared `temperature_c` number column, plus three rows.
    private func makeReadings() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("readings", columns: [
            DeclaredColumn(name: "temperature_c", type: .number),
        ])
        for celsius in [21.5, 12.0, 30.25] {
            try await database.userTables.insert(["temperature_c": .number(celsius)], into: "readings")
        }
        return database
    }

    @Test("a generated column answers a range query over rows stored as JSON (PRD §9.3)")
    func generatedColumnQuery() async throws {
        let database = try await makeReadings()
        let warm = try await database.read { db in
            try Double.fetchAll(db, sql: """
            SELECT temperature_c FROM "user_readings" WHERE temperature_c > 18 ORDER BY id
            """)
        }
        #expect(warm == [21.5, 30.25])
    }

    @Test("the query planner uses the generated column's index")
    func queryPlanUsesIndex() async throws {
        let database = try await makeReadings()
        let plan = try await database.read { db -> String in
            let rows = try Row.fetchAll(db, sql: """
            EXPLAIN QUERY PLAN SELECT * FROM "user_readings" WHERE "temperature_c" > 18
            """)
            return rows.compactMap { $0["detail"] as String? }.joined(separator: "\n")
        }
        #expect(plan.contains("idx_user_readings__temperature_c"), "plan was: \(plan)")
    }

    @Test("promote to column makes existing rows queryable immediately (DESIGN §10)")
    func promoteColumnOnExistingRows() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("readings", columns: [])
        for sensor in ["attic", "attic", "garage"] {
            try await database.userTables.insert(["sensor": .string(sensor)], into: "readings")
        }
        try await database.userTables.promoteColumn("sensor", type: .text, in: "readings")
        let attic = try await database.read { db in
            try Int.fetchOne(db, sql: #"SELECT COUNT(*) FROM "user_readings" WHERE sensor = 'attic'"#)
        }
        #expect(attic == 2)
        let plan = try await database.read { db -> String in
            let rows = try Row.fetchAll(db, sql: """
            EXPLAIN QUERY PLAN SELECT * FROM "user_readings" WHERE "sensor" = 'attic'
            """)
            return rows.compactMap { $0["detail"] as String? }.joined(separator: "\n")
        }
        #expect(plan.contains("idx_user_readings__sensor"), "plan was: \(plan)")
    }

    @Test("a json column creates no generated column (DESIGN §10)")
    func jsonColumnIsNotGenerated() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("events", columns: [
            DeclaredColumn(name: "payload", type: .json),
            DeclaredColumn(name: "kind", type: .text),
        ])
        let tables = try await database.userTables.listTables()
        let events = try #require(tables.first)
        #expect(events.declaredColumns.map(\.name) == ["kind"])
        let indexes = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'user_events' AND sql IS NOT NULL
            """)
        }
        #expect(indexes == ["idx_user_events__kind"])
    }

    @Test("promoting a json column is rejected")
    func promotingJSONIsRejected() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("events", columns: [])
        await #expect(throws: UserTableError.jsonColumnCannotBePromoted("payload")) {
            try await database.userTables.promoteColumn("payload", type: .json, in: "events")
        }
    }

    @Test("listTables reports declared and promoted columns alike (DESIGN §10)")
    func listTablesReportsColumns() async throws {
        let database = try await makeReadings()
        try await database.userTables.promoteColumn("sensor", type: .text, in: "readings")
        try await database.userTables.createTable("notes", columns: [])
        let tables = try await database.userTables.listTables()
        #expect(tables.map(\.name) == ["notes", "readings"])
        let readings = try #require(tables.first { $0.name == "readings" })
        #expect(readings.rowCount == 3)
        #expect(readings.declaredColumns == [
            DeclaredColumn(name: "temperature_c", type: .number),
            DeclaredColumn(name: "sensor", type: .text),
        ])
        let notes = try #require(tables.first { $0.name == "notes" })
        #expect(notes.rowCount == 0)
        #expect(notes.declaredColumns.isEmpty)
    }

    @Test("dropTable removes the table and reports a missing one")
    func dropTable() async throws {
        let database = try await makeReadings()
        try await database.userTables.dropTable("readings")
        #expect(try await database.userTables.listTables().isEmpty)
        await #expect(throws: UserTableError.tableNotFound("readings")) {
            try await database.userTables.dropTable("readings")
        }
    }

    @Test("a stored row must be a JSON object")
    func insertRejectsNonObjects() async throws {
        let database = try await makeReadings()
        await #expect(throws: UserTableError.rowIsNotAnObject("array")) {
            try await database.userTables.insert(.array([1, 2]), into: "readings")
        }
        await #expect(throws: UserTableError.rowIsNotAnObject("number")) {
            try await database.userTables.insert(.number(3), into: "readings")
        }
    }

    @Test("created_at and updated_at default to ISO-8601 UTC")
    func timestampDefaults() async throws {
        let database = try await makeReadings()
        let created = try await database.read { db in
            try String.fetchOne(db, sql: #"SELECT created_at FROM "user_readings" WHERE id = 1"#)
        }
        let value = try #require(created)
        #expect(value.count == 24)
        #expect(value.hasSuffix("Z"))
        #expect(value.contains("T"))
    }
}

@Suite("SQL identifier validation")
struct SQLIdentifierTests {
    static let rejected = [
        #""drop"; --"#,
        "Readings",
        "1abc",
        "",
        "user readings",
        "réadings",
        "a-b",
        "_x",
        "a__b",
        "a___b",
    ]

    @Test("rejects anything outside ^[a-z][a-z0-9_]*$", arguments: rejected)
    func rejectsInvalid(candidate: String) {
        #expect(SQLIdentifier.isValid(candidate) == false)
        #expect(throws: UserTableError.invalidIdentifier(candidate)) {
            _ = try SQLIdentifier(candidate)
        }
    }

    @Test("two names whose joined index names would match get different index names (review 2026-11-15, 14)")
    func indexNamesDoNotCollide() throws {
        let first = try UserTables.indexName(table: SQLIdentifier("user_a"), column: SQLIdentifier("b_c"))
        let second = try UserTables.indexName(table: SQLIdentifier("user_a_b"), column: SQLIdentifier("c"))
        #expect(first != second)
        #expect(first.rawValue == "idx_user_a__b_c")
    }

    @Test("tables a/b_c and a_b/c both keep their index (fails with the single-underscore join)")
    func collidingTablesBothIndexed() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("a", columns: [DeclaredColumn(name: "b_c", type: .text)])
        try await tables.createTable("a_b", columns: [DeclaredColumn(name: "c", type: .text)])
        let indexes = try await database.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_user%'"
            )
        }
        #expect(Set(indexes) == ["idx_user_a__b_c", "idx_user_a_b__c"])
    }

    @Test("accepts and quotes valid identifiers")
    func acceptsValid() throws {
        #expect(try SQLIdentifier("readings").quoted == #""readings""#)
        #expect(try SQLIdentifier("a1_b2").rawValue == "a1_b2")
    }

    @Test("an invalid table name is rejected before any SQL runs", arguments: rejected)
    func createTableRejectsInvalidNames(candidate: String) async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: UserTableError.invalidIdentifier(candidate)) {
            try await database.userTables.createTable(candidate, columns: [])
        }
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("an invalid column name is rejected before the table is created")
    func createTableRejectsInvalidColumns() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: UserTableError.invalidIdentifier("Temp")) {
            try await database.userTables.createTable("readings", columns: [
                DeclaredColumn(name: "Temp", type: .number),
            ])
        }
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("reserved and duplicate column names are rejected")
    func reservedAndDuplicateColumns() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: UserTableError.reservedColumnName("data")) {
            try await database.userTables.createTable("readings", columns: [
                DeclaredColumn(name: "data", type: .text),
            ])
        }
        await #expect(throws: UserTableError.reservedColumnName("rowid"), "rowid aliases cannot be shadowed") {
            try await database.userTables.createTable("readings", columns: [
                DeclaredColumn(name: "rowid", type: .number),
            ])
        }
        await #expect(throws: UserTableError.columnAlreadyExists(table: "readings", column: "temp")) {
            try await database.userTables.createTable("readings", columns: [
                DeclaredColumn(name: "temp", type: .number),
                DeclaredColumn(name: "temp", type: .text),
            ])
        }
        try await database.userTables.createTable("readings", columns: [
            DeclaredColumn(name: "temp", type: .number),
        ])
        await #expect(throws: UserTableError.columnAlreadyExists(table: "readings", column: "temp")) {
            try await database.userTables.promoteColumn("temp", type: .number, in: "readings")
        }
    }

    @Test("metadata keeps datetime apart from text and follows promote, rename and drop (v004)")
    func metadataStaysInSync() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("events", columns: [
            DeclaredColumn(name: "seen_at", type: .datetime),
            DeclaredColumn(name: "label", type: .text),
            DeclaredColumn(name: "extra", type: .json),
        ])
        try await tables.promoteColumn("score", type: .number, in: "events")
        var info = try #require(await tables.listTables().first)
        #expect(info.declaredColumns == [
            DeclaredColumn(name: "seen_at", type: .datetime),
            DeclaredColumn(name: "label", type: .text),
            DeclaredColumn(name: "score", type: .number),
        ])
        #expect(info.createdAt != nil)

        try await tables.renameTable("events", to: "log")
        info = try #require(await tables.listTables().first)
        #expect(info.name == "log")
        #expect(info.declaredColumns.first?.type == .datetime)
        let counts = try await database.read { db in
            try [
                Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meta_user_table_columns WHERE \"table\" = 'log'"),
                Int.fetchOne(db, sql: "SELECT COUNT(*) FROM meta_user_table_columns WHERE \"table\" = 'events'"),
            ]
        }
        #expect(counts == [3, 0])

        try await tables.dropTable("log")
        let left = try await database.read { db in
            try Int.fetchOne(db, sql: """
            SELECT (SELECT COUNT(*) FROM meta_user_tables) + (SELECT COUNT(*) FROM meta_user_table_columns)
            """)
        }
        #expect(left == 0)
    }

    @Test("a column with no metadata row falls back to its SQLite affinity")
    func affinityFallback() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("t", columns: [DeclaredColumn(name: "when_at", type: .datetime)])
        try await database.write { db in
            try db.execute(sql: "DELETE FROM meta_user_table_columns")
        }
        let info = try #require(await database.userTables.listTables().first)
        #expect(info.declaredColumns == [DeclaredColumn(name: "when_at", type: .text)])
    }
}
