import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// User tables grow a generated column for each scalar key that first appears (or first turns scalar) after the
/// row the table was created from (2026-11-04: a `value: null` first row left `user_humidity` without `value`).
@Suite("User table column growth")
struct UserTablesColumnGrowthTests {
    /// What the Store executor does per row, without the cache: create from the first row, grow, insert.
    private func store(_ row: JSONValue, into table: String, _ database: AppDatabase) async throws {
        try await database.write { db in
            let members = try #require(row.objectValue)
            if try !db.tableExists(UserTables.physicalName(of: table).rawValue) {
                try UserTables.createTable(table, columns: UserTables.inferredColumns(from: members), db: db)
            }
            _ = try UserTables.addMissingScalarColumns(for: members, to: table, known: [], db: db)
            try UserTables.insert(row, into: table, db: db)
        }
    }

    private func columns(_ table: String, _ database: AppDatabase) async throws -> [DeclaredColumn] {
        try await database.read { db in
            try UserTables.declaredColumns(of: UserTables.physicalName(of: table), db: db)
        }
    }

    private func executor(_ database: AppDatabase) -> (StoreExecutor, (JSONValue) async throws -> Void) {
        let executor = StoreExecutor(database: database)
        let action = Action(
            slug: "store_humidity", type: .store, name: "Store humidity",
            config: ["table": "humidity", "mode": "insert", "row": "{{ reading }}"]
        )
        let flow = Flow(slug: "humidity", name: "Humidity", actions: [action])
        return (executor, { reading in
            _ = try await executor.execute(ExecutionInput(
                flow: flow, action: action, event: reading, context: ["reading": reading],
                run: Run(flowID: flow.id, flowVersion: 1, startedAt: instant()), attempt: 1
            ))
        })
    }

    @Test("a key null in the first row gets a column when a number arrives; the first row reads NULL")
    func nullFirstRowGrows() async throws {
        let database = try AppDatabase.inMemory()
        try await store(["sensor": "bath", "value": nil], into: "humidity", database)
        #expect(try await columns("humidity", database).map(\.name) == ["sensor"])

        try await store(["sensor": "bath", "value": 42.5], into: "humidity", database)
        #expect(try await columns("humidity", database) == [
            DeclaredColumn(name: "sensor", type: .text), DeclaredColumn(name: "value", type: .number),
        ])
        let result = try await database.userTables.query(sql: "SELECT value FROM user_humidity ORDER BY id")
        #expect(result.rows == [[.null], [42.5]])
        let indexed = try await database.read { db in
            try db.indexes(on: "user_humidity").map(\.name)
        }
        #expect(indexed.contains("idx_user_humidity__value"))
    }

    @Test("a key that first appears in the third row gets a column")
    func keyInThirdRow() async throws {
        let database = try AppDatabase.inMemory()
        try await store(["room": "hall"], into: "events", database)
        try await store(["room": "hall"], into: "events", database)
        try await store(["room": "hall", "motion": true, "label": "front"], into: "events", database)
        #expect(try await columns("events", database) == [
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "label", type: .text),
            DeclaredColumn(name: "motion", type: .boolean),
        ], "new keys are added in key order, after the existing columns")
        let result = try await database.userTables.query(sql: "SELECT motion, label FROM user_events ORDER BY id")
        #expect(result.rows.last == [1, "front"], "booleans read as INTEGER, as for first-row columns")
    }

    @Test("nested objects and arrays stay in data")
    func nestedKeysSkipped() async throws {
        let database = try AppDatabase.inMemory()
        try await store(["room": "hall"], into: "events", database)
        try await store(["room": "hall", "meta": ["a": 1], "tags": ["x"], "gone": nil], into: "events", database)
        #expect(try await columns("events", database).map(\.name) == ["room"])
    }

    @Test("a declared column of the same name wins and is not altered")
    func declaredColumnUntouched() async throws {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("humidity", columns: [DeclaredColumn(name: "value", type: .text)])
        try await store(["value": 42.5, "extra": 1], into: "humidity", database)
        #expect(try await columns("humidity", database) == [
            DeclaredColumn(name: "value", type: .text), DeclaredColumn(name: "extra", type: .number),
        ])
        let declaredType = try await database.read { db in
            try String.fetchOne(
                db, sql: "SELECT type FROM pragma_table_xinfo('user_humidity') WHERE name = 'value'"
            )
        }
        #expect(declaredType == "TEXT")
    }

    @Test("reserved keys never become columns and do not fail the insert")
    func reservedKeysSkipped() async throws {
        let database = try AppDatabase.inMemory()
        try await store(["room": "hall"], into: "events", database)
        try await store(
            ["room": "hall", "id": 7, "data": "x", "created_at": "now", "updated_at": "now", "rowid": 1],
            into: "events", database
        )
        #expect(try await columns("events", database).map(\.name) == ["room"])
        #expect(try await database.userTables.listTables().first?.rowCount == 2)
    }

    @Test("the column type is fixed by the first scalar; a later string reads through REAL affinity")
    func firstScalarFixesType() async throws {
        let database = try AppDatabase.inMemory()
        try await store(["value": nil], into: "humidity", database)
        try await store(["value": 40], into: "humidity", database)
        try await store(["value": "high"], into: "humidity", database)
        #expect(try await columns("humidity", database) == [DeclaredColumn(name: "value", type: .number)])
        let result = try await database.userTables.query(sql: "SELECT value FROM user_humidity ORDER BY id")
        #expect(result.rows == [[.null], [40], ["high"]])
    }

    @Test("Store executor end to end: a null first row, then a number, gives a queryable column")
    func executorTwoRows() async throws {
        let database = try AppDatabase.inMemory()
        let (_, run) = executor(database)
        try await run(["sensor": "bath", "value": nil])
        try await run(["sensor": "bath", "value": 42.5])
        let result = try await database.userTables.query(sql: "SELECT value FROM user_humidity ORDER BY id")
        #expect(result.rows == [[.null], [42.5]])
        #expect(try await database.userTables.listTables().first?.declaredColumns.map(\.name) == ["sensor", "value"])
    }

    @Test("the executor's column cache is invalidated by drop and recreate")
    func cacheInvalidatedByDropAndRecreate() async throws {
        let database = try AppDatabase.inMemory()
        let (executor, run) = executor(database)
        try await run(["a": 1, "b": 2])
        let cached = try await database.read { db in
            try executor.columnCache.columns(of: "user_humidity", schemaVersion: StoreExecutor.schemaVersion(db))
        }
        #expect(cached.isSuperset(of: ["a", "b"]))

        try await database.userTables.dropTable("humidity")
        try await database.userTables.createTable("humidity", columns: [DeclaredColumn(name: "a", type: .number)])
        try await run(["a": 1, "b": 2])
        #expect(try await columns("humidity", database).map(\.name) == ["a", "b"])
    }

    @Test("a pooled read connection sees a grown column without reopening")
    func readConnectionSeesGrowth() async throws {
        try await withTemporaryDatabase { database in
            let (_, run) = executor(database)
            try await run(["value": nil])
            let before = try await database.userTables.query(sql: "SELECT * FROM user_humidity")
            #expect(!before.columns.map(\.name).contains("value"))
            try await run(["value": 55])
            let after = try await database.userTables.query(sql: "SELECT value FROM user_humidity ORDER BY id")
            #expect(after.rows == [[.null], [55]])
        }
    }

    @Test("ColumnCache serves an entry only for the schema version it was stored with")
    func cacheKeyedBySchemaVersion() {
        let cache = ColumnCache()
        cache.store(["a"], for: "user_t", schemaVersion: 3)
        #expect(cache.columns(of: "user_t", schemaVersion: 3) == ["a"])
        #expect(cache.columns(of: "user_t", schemaVersion: 4).isEmpty)
        cache.store(["b"], for: "user_u", schemaVersion: 4)
        #expect(cache.columns(of: "user_t", schemaVersion: 4).isEmpty, "a new version drops older entries")
    }

    @Test("a table stops growing columns at the cap; later keys stay in data and Store still works")
    func columnCap() async throws {
        let database = try AppDatabase.inMemory()
        let cap = maxGeneratedColumns
        func key(_ n: Int) -> String {
            "k" + String(format: "%04d", n)
        }
        let first: JSONValue = .object(["k0000": 0])
        try await store(first, into: "wide", database)
        // One row with far more scalar keys than the cap.
        let members = Dictionary(uniqueKeysWithValues: (0 ..< cap + 40).map { (key($0), JSONValue.number(Double($0))) })
        try await store(.object(members), into: "wide", database)
        #expect(try await columns("wide", database).count == cap)
        // The table still takes rows (SQLite's 2,000-column limit is nowhere near).
        try await store(.object(["k0000": 1, "extra_key": "x"]), into: "wide", database)
        let result = try await database.userTables.query(
            sql: "SELECT json_extract(data, '$.\(key(cap + 39))') FROM user_wide ORDER BY id"
        )
        #expect(result.rows == [[.null], [.number(Double(cap + 39))], [.null]])
        #expect(try await columns("wide", database).count == cap)
    }

    @Test("the first row of a new table is capped too")
    func firstRowCap() {
        let members = Dictionary(uniqueKeysWithValues: (0 ..< 500).map { ("c\($0)", JSONValue.number(1)) })
        #expect(UserTables.inferredColumns(from: members).count == maxGeneratedColumns)
    }
}
