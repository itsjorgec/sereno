import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("UserTables query API (Data tab)")
struct UserTablesQueryTests {
    /// `readings(room text, temperature_c number, motion boolean, seen_at datetime)` with five rows.
    private func makeReadings() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("readings", columns: [
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "temperature_c", type: .number),
            DeclaredColumn(name: "motion", type: .boolean),
            DeclaredColumn(name: "seen_at", type: .datetime),
            DeclaredColumn(name: "payload", type: .json),
        ])
        let rows: [JSONValue] = [
            [
                "room": "attic",
                "temperature_c": 21.5,
                "motion": true,
                "seen_at": "2026-09-28T10:00:00.000Z",
                "payload": ["battery": 90],
            ],
            ["room": "garage", "temperature_c": 12, "motion": false, "seen_at": "2026-09-29T10:00:00.000Z"],
            ["room": "attic", "temperature_c": 30.25, "motion": false, "seen_at": "2026-09-30T09:00:00.000Z"],
            ["room": "kitchen_50%", "temperature_c": 19, "motion": true, "seen_at": "2026-09-30T11:00:00.000Z"],
            ["room": "", "temperature_c": 15],
        ]
        for row in rows {
            try await tables.insert(row, into: "readings")
        }
        return database
    }

    private let now = StoreTimestamp.date(from: "2026-09-30T12:00:00.000Z") ?? Date()

    private func ids(_ page: RowPage) -> [Int64] {
        page.rows.map(\.id)
    }

    // MARK: Schema

    @Test("schema lists built-in and generated columns with logical types (PRAGMA table_xinfo)")
    func schemaColumns() async throws {
        let database = try await makeReadings()
        let schema = try await database.userTables.schema(of: "readings")
        let byName = Dictionary(uniqueKeysWithValues: schema.map { ($0.name, $0) })
        #expect(schema.map(\.name) == [
            "id", "data", "created_at", "updated_at", "room", "temperature_c", "motion", "seen_at",
        ])
        #expect(byName["id"]?.isPrimaryKey == true)
        #expect(byName["id"]?.type == .number)
        #expect(byName["data"]?.type == .json)
        #expect(byName["created_at"]?.type == .datetime)
        #expect(byName["room"]?.isGenerated == true)
        #expect(byName["room"]?.type == .text)
        #expect(byName["temperature_c"]?.type == .number)
        #expect(byName["motion"]?.type == .boolean)
        #expect(byName["seen_at"]?.type == .datetime, "a TEXT column holding only timestamps reads as datetime")
        #expect(byName["data"]?.isBuiltIn == true)
        #expect(byName["room"]?.isBuiltIn == false)
    }

    @Test("schema of a missing table throws tableNotFound")
    func schemaMissingTable() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: UserTableError.tableNotFound("nope")) {
            try await database.userTables.schema(of: "nope")
        }
    }

    @Test("overview adds first and last write; an empty table has neither")
    func overviewDates() async throws {
        let database = try await makeReadings()
        try await database.userTables.createTable("empty", columns: [])
        let overview = try await database.userTables.overview()
        #expect(overview.map(\.name) == ["empty", "readings"])
        #expect(overview[0].createdAt == nil)
        #expect(overview[0].lastWriteAt == nil)
        #expect(overview[1].info.rowCount == 5)
        #expect(overview[1].createdAt != nil)
        #expect(overview[1].lastWriteAt != nil)
    }

    // MARK: Rows

    @Test("rows pages with total and matching counts, values aligned with columns")
    func paging() async throws {
        let database = try await makeReadings()
        let page = try await database.userTables.rows(in: "readings", page: PageRequest(offset: 2, limit: 2))
        #expect(ids(page) == [3, 4])
        #expect(page.totalCount == 5)
        #expect(page.matchingCount == 5)
        #expect(page.offset == 2)
        let room = try #require(page.columns.firstIndex { $0.name == "room" })
        let motion = try #require(page.columns.firstIndex { $0.name == "motion" })
        let data = try #require(page.columns.firstIndex { $0.name == "data" })
        #expect(page.rows[0].values[room] == "attic")
        #expect(page.rows[0].values[motion] == false, "booleans come back as JSON booleans")
        #expect(page.rows[0].values[data]["temperature_c"] == 30.25, "data parses as a JSON object")
    }

    @Test("text operators: is, is not, contains (LIKE-escaped), starts with, is empty")
    func textFilters() async throws {
        let tables = try await makeReadings().userTables
        func matching(_ op: RowFilter.Operator, _ value: String = "") async throws -> [Int64] {
            try await ids(tables.rows(
                in: "readings",
                filters: [RowFilter(column: "room", op: op, value: value)],
                sort: [],
                page: PageRequest(limit: 50)
            ))
        }
        #expect(try await matching(.equals, "attic") == [1, 3])
        #expect(try await matching(.notEquals, "attic") == [2, 4, 5])
        #expect(try await matching(.contains, "50%") == [4], "% is literal, not a wildcard")
        #expect(try await matching(.contains, "%") == [4])
        #expect(try await matching(.startsWith, "ga") == [2])
        #expect(try await matching(.isEmpty) == [5])
        #expect(try await matching(.isNotEmpty) == [1, 2, 3, 4])
    }

    @Test("number operators and between (bounds in either order)")
    func numberFilters() async throws {
        let tables = try await makeReadings().userTables
        func matching(_ filter: RowFilter) async throws -> [Int64] {
            try await ids(tables.rows(in: "readings", filters: [filter], sort: [], page: PageRequest(limit: 50)))
        }
        #expect(try await matching(RowFilter(column: "temperature_c", op: .gt, value: "20")) == [1, 3])
        #expect(try await matching(RowFilter(column: "temperature_c", op: .le, value: "15")) == [2, 5])
        #expect(try await matching(RowFilter(column: "temperature_c", op: .eq, value: "19")) == [4])
        #expect(try await matching(RowFilter(column: "temperature_c", op: .ne, value: "19")) == [1, 2, 3, 5])
        #expect(try await matching(
            RowFilter(column: "temperature_c", op: .between, value: "22", secondValue: "12")
        ) == [1, 2, 4, 5])
        #expect(try await matching(RowFilter(column: "id", op: .ge, value: "4")) == [4, 5])
    }

    @Test("a non-numeric number filter throws before any SQL runs")
    func invalidNumber() async throws {
        let tables = try await makeReadings().userTables
        await #expect(throws: RowQueryError.invalidValue(
            column: "temperature_c",
            value: "warm",
            expected: "a number"
        )) {
            try await tables.rows(
                in: "readings",
                filters: [RowFilter(column: "temperature_c", op: .gt, value: "warm")],
                sort: [],
                page: PageRequest()
            )
        }
    }

    @Test("boolean operators")
    func booleanFilters() async throws {
        let tables = try await makeReadings().userTables
        let yes = try await tables.rows(
            in: "readings",
            filters: [RowFilter(column: "motion", op: .isTrue)],
            sort: [],
            page: PageRequest()
        )
        let no = try await tables.rows(
            in: "readings",
            filters: [RowFilter(column: "motion", op: .isFalse)],
            sort: [],
            page: PageRequest()
        )
        #expect(ids(yes) == [1, 4])
        #expect(ids(no) == [2, 3])
    }

    @Test("datetime operators: before, after (date-only accepted), between, last 24 h relative to now")
    func datetimeFilters() async throws {
        let tables = try await makeReadings().userTables
        func matching(_ filter: RowFilter) async throws -> [Int64] {
            try await ids(tables.rows(
                in: "readings", query: RowQuery(filters: [filter]), page: PageRequest(limit: 50), now: now
            ))
        }
        #expect(try await matching(RowFilter(column: "seen_at", op: .before, value: "2026-09-29")) == [1])
        #expect(try await matching(RowFilter(column: "seen_at", op: .after, value: "2026-09-29T12:00:00Z")) == [3, 4])
        #expect(try await matching(
            RowFilter(column: "seen_at", op: .between, value: "2026-09-30", secondValue: "2026-09-29")
        ) == [2])
        #expect(try await matching(RowFilter(column: "seen_at", op: .last24Hours)) == [3, 4])
        #expect(try await matching(RowFilter(column: "seen_at", op: .last7Days)) == [1, 2, 3, 4])
    }

    @Test("json key exists, on the data column")
    func jsonKeyExists() async throws {
        let tables = try await makeReadings().userTables
        let page = try await tables.rows(
            in: "readings", filters: [RowFilter(column: "data", op: .keyExists, value: "payload")],
            sort: [], page: PageRequest()
        )
        #expect(ids(page) == [1])
    }

    @Test("an operator from another type and an unknown column are refused")
    func wrongOperatorAndColumn() async throws {
        let tables = try await makeReadings().userTables
        await #expect(throws: RowQueryError.operatorNotAllowed(column: "room", op: ">")) {
            try await tables.rows(
                in: "readings",
                filters: [RowFilter(column: "room", op: .gt, value: "1")],
                sort: [],
                page: PageRequest()
            )
        }
        await #expect(throws: RowQueryError.unknownColumn("nope")) {
            try await tables.rows(in: "readings", filters: [], sort: [RowSort(column: "nope")], page: PageRequest())
        }
    }

    @Test("filters AND together and matchingCount reflects them")
    func combinedFilters() async throws {
        let tables = try await makeReadings().userTables
        let page = try await tables.rows(in: "readings", filters: [
            RowFilter(column: "room", op: .equals, value: "attic"),
            RowFilter(column: "temperature_c", op: .gt, value: "25"),
        ], sort: [], page: PageRequest())
        #expect(ids(page) == [3])
        #expect(page.matchingCount == 1)
        #expect(page.totalCount == 5)
    }

    @Test("quick search matches data text case-insensitively or an exact id")
    func quickSearch() async throws {
        let tables = try await makeReadings().userTables
        let garage = try await tables.rows(in: "readings", query: RowQuery(search: "GARAGE"), page: PageRequest())
        #expect(ids(garage) == [2])
        let byID = try await tables.rows(in: "readings", query: RowQuery(search: "5"), page: PageRequest())
        #expect(ids(byID).contains(5))
    }

    @Test("multi-column sort: primary then secondary, id breaks ties")
    func multiSort() async throws {
        let tables = try await makeReadings().userTables
        let page = try await tables.rows(
            in: "readings", filters: [],
            sort: [RowSort(column: "room"), RowSort(column: "temperature_c", ascending: false)],
            page: PageRequest(limit: 50)
        )
        #expect(ids(page) == [5, 3, 1, 2, 4])
    }

    // MARK: Delete, rename

    @Test("deleteRows removes exactly the given ids")
    func deleteRows() async throws {
        let tables = try await makeReadings().userTables
        let deleted = try await tables.deleteRows(ids: [1, 3, 99], in: "readings")
        #expect(deleted == 2)
        let page = try await tables.rows(in: "readings")
        #expect(ids(page) == [2, 4, 5])
        #expect(try await tables.deleteRows(ids: [], in: "readings") == 0)
    }

    @Test("renameTable moves rows and renames indexes, so the old name can be reused")
    func renameTable() async throws {
        let database = try await makeReadings()
        let tables = database.userTables
        try await tables.renameTable("readings", to: "sensor_log")
        let names = try await tables.listTables().map(\.name)
        #expect(names == ["sensor_log"])
        #expect(try await tables.rows(in: "sensor_log").totalCount == 5)
        let indexes = try await database.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_user%'"
            )
        }
        #expect(indexes.count == 4)
        #expect(indexes.allSatisfy { $0.hasPrefix("idx_user_sensor_log_") }, "indexes: \(indexes)")
        try await tables.createTable("readings", columns: [DeclaredColumn(name: "room", type: .text)])
    }

    @Test("renameTable refuses an existing name and an invalid one")
    func renameRefusals() async throws {
        let tables = try await makeReadings().userTables
        try await tables.createTable("other", columns: [])
        await #expect(throws: RowQueryError.tableAlreadyExists("other")) {
            try await tables.renameTable("readings", to: "other")
        }
        await #expect(throws: UserTableError.invalidIdentifier("Bad Name")) {
            try await tables.renameTable("readings", to: "Bad Name")
        }
    }

    // MARK: Query mode

    @Test("query returns columns, typed values, and a duration")
    func querySelect() async throws {
        let tables = try await makeReadings().userTables
        let result = try await tables.query(sql: """
        SELECT room, COUNT(*) AS n, MAX(temperature_c) AS hottest FROM user_readings
        WHERE room <> '' GROUP BY room ORDER BY room
        """)
        #expect(result.columns.map(\.name) == ["room", "n", "hottest"])
        #expect(result.columns.map(\.type) == [.text, .number, .number])
        #expect(result.rows.first == ["attic", 2, 30.25])
        #expect(result.isTruncated == false)
        #expect(result.duration >= .zero)
    }

    @Test("query caps rows at the limit and says it truncated")
    func queryLimit() async throws {
        let tables = try await makeReadings().userTables
        let result = try await tables.query(sql: "SELECT id FROM user_readings", limit: 2)
        #expect(result.rows.count == 2)
        #expect(result.isTruncated)
    }

    @Test("query parses JSON text cells, and WITH and json_each are allowed")
    func queryJSONAndCTE() async throws {
        let tables = try await makeReadings().userTables
        let result = try await tables.query(sql: """
        -- comment first
        WITH warm AS (SELECT * FROM user_readings WHERE temperature_c > 20)
        SELECT data, (SELECT COUNT(*) FROM json_each(warm.data)) AS keys FROM warm ORDER BY id
        """)
        #expect(result.columns.first?.type == .json)
        #expect(result.rows.first?.first?["room"] == "attic")
    }

    @Test("query refuses writes, PRAGMA and multiple statements")
    func queryRefusesWrites() async throws {
        let tables = try await makeReadings().userTables
        for sql in ["DELETE FROM user_readings", "PRAGMA user_version = 3", "  update user_readings set data = '{}'"] {
            await #expect(throws: QueryError.self) { try await tables.query(sql: sql) }
            do {
                _ = try await tables.query(sql: sql)
            } catch let error as QueryError {
                #expect(error.kind == .notReadOnly, "\(sql)")
            }
        }
        do {
            _ = try await tables.query(sql: "SELECT 1; DELETE FROM user_readings")
            Issue.record("expected multipleStatements")
        } catch let error as QueryError {
            #expect(error.kind == .multipleStatements)
        }
        #expect(try await tables.rows(in: "readings").totalCount == 5)
    }

    @Test("query refuses engine tables, sqlite_master and pragma table functions")
    func queryRefusesEngineTables() async throws {
        let tables = try await makeReadings().userTables
        let refused: [(String, String)] = [
            ("SELECT * FROM flows", "flows"),
            ("SELECT * FROM meta_user_tables", "meta_user_tables"),
            ("SELECT * FROM meta_user_table_columns", "meta_user_table_columns"),
            ("SELECT COUNT(*) FROM runs", "runs"),
            ("SELECT name FROM sqlite_master", "sqlite_master"),
            ("SELECT * FROM pragma_table_info('flows')", "pragma_table_info"),
            ("SELECT r.id FROM user_readings r JOIN settings s ON 1", "settings"),
            ("WITH x AS (SELECT * FROM credentials) SELECT * FROM x", "credentials"),
        ]
        for (sql, table) in refused {
            do {
                _ = try await tables.query(sql: sql)
                Issue.record("expected \(sql) to be refused")
            } catch let error as QueryError {
                #expect(error.kind == .forbiddenTable(table), "\(sql): \(error.kind)")
            }
        }
    }

    @Test("query admits builtin_device_events and the tables behind it, nothing else (D-57)")
    func queryAdmitsBuiltinViews() async throws {
        let database = try await makeReadings()
        let log = DeviceLogRepository(database: database)
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "lamp", backend: "sim", name: "Lamp", room: "Den", type: "light", capabilities: [],
                lastSeen: nil, reachable: true, removedAt: nil
            ),
        ])
        try await log.append([DeviceLogEntry(
            deviceID: "lamp", capability: "on", value: true, previous: false, kind: .state,
            observedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )])
        let tables = database.userTables
        #expect(UserTables.builtinViews == ["builtin_device_events"])
        let result = try await tables.query(sql: "SELECT device_name, room, capability FROM builtin_device_events")
        #expect(result.rows == [["Lamp", "Den", "on"]])
        _ = try await tables.query(sql: "SELECT COUNT(*) FROM device_state_log")
        _ = try await tables.query(sql: "SELECT COUNT(*) FROM devices_cache")
        for table in ["runs", "flows", "credentials", "settings"] {
            do {
                _ = try await tables.query(sql: "SELECT e.id FROM builtin_device_events e JOIN \(table) ON 1")
                Issue.record("expected \(table) to be refused")
            } catch let error as QueryError {
                #expect(error.kind == .forbiddenTable(table))
                #expect(error.message.hasPrefix("Queries can read only user tables (user_*) and the built-in views"))
            }
        }
    }

    @Test("a syntax error carries SQLite's message and the offset of the bad token")
    func querySyntaxError() async throws {
        let tables = try await makeReadings().userTables
        do {
            _ = try await tables.query(sql: "SELECT nope FROM user_readings")
            Issue.record("expected an error")
        } catch let error as QueryError {
            #expect(error.kind == .sqlite)
            #expect(error.message.contains("no such column: nope"))
            #expect(error.offset == 7)
        }
        do {
            _ = try await tables.query(sql: "   ")
            Issue.record("expected an error")
        } catch let error as QueryError {
            #expect(error.kind == .empty)
        }
    }

    @Test("leadingKeyword skips whitespace and both comment styles")
    func leadingKeyword() {
        #expect(UserTables.leadingKeyword(of: "  /* hi */ -- x\n select 1") == "SELECT")
        #expect(UserTables.leadingKeyword(of: "with a as (select 1) select * from a") == "WITH")
        #expect(UserTables.leadingKeyword(of: "/* open") == nil)
        #expect(UserTables.leadingKeyword(of: "") == nil)
    }
}
