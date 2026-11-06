import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// A user-table write that ran DDL and then threw rolls back the schema; the next write must see the database as
/// it is, not as GRDB's schema cache or the Store executor's column cache last saw it inside the failed transaction.
@Suite("User tables after a rolled-back write")
struct UserTablesRollbackTests {
    enum Backing: String, CaseIterable, CustomTestStringConvertible {
        case memory
        case file

        var testDescription: String {
            rawValue
        }
    }

    private static func withDatabase(_ backing: Backing, _ body: (AppDatabase) async throws -> Void) async throws {
        switch backing {
        case .memory: try await body(AppDatabase.inMemory())
        case .file: try await withTemporaryDatabase(body)
        }
    }

    private static let upsertEach: [String: JSONValue] = [
        "table": "latest", "mode": "upsert", "key_fields": ["room"], "each": "{{ get.readings }}",
        "row": ["room": "{{ item.room }}", "value": "{{ item.value }}"],
    ]
    private static let badBatch: JSONValue = [["room": "bath", "value": 2], ["room": "hall", "value": 3], ["value": 4]]
    private static let goodBatch: JSONValue = [["room": "bath", "value": 2], ["room": "hall", "value": 3]]
    private static let singleInsert: [String: JSONValue] = ["table": "latest", "row": ["room": "attic", "value": 1]]

    private static func execute(
        _ config: [String: JSONValue],
        readings: JSONValue = [],
        _ executor: StoreExecutor
    ) async throws -> JSONValue {
        let action = Action(slug: "store_rows", type: .store, name: "Store rows", config: config)
        let flow = Flow(slug: "rollback", name: "Rollback", actions: [action])
        let input = ExecutionInput(
            flow: flow,
            action: action,
            event: [:],
            context: ["get": ["readings": readings]],
            run: Run(flowID: flow.id, flowVersion: 1, startedAt: instant()),
            attempt: 1
        )
        return try await executor.execute(input).output
    }

    /// The code of the ActionError `body` throws, or `nil` (recording an issue) when it throws nothing else.
    private static func failureCode(_ body: () async throws -> JSONValue) async -> String? {
        do {
            _ = try await body()
            Issue.record("expected an ActionError")
        } catch let error as ActionError {
            return error.code
        } catch {
            Issue.record("expected an ActionError, got \(error)")
        }
        return nil
    }

    private static func data(_ table: String, _ database: AppDatabase) async throws -> [String] {
        try await database.read { db in
            try String.fetchAll(db, sql: "SELECT data FROM \"user_\(table)\" ORDER BY id")
        }
    }

    @Test(
        "A: a new table rolled back by a failed upsert-each takes a later insert and upsert",
        arguments: Backing.allCases
    )
    func newTableRolledBack(_ backing: Backing) async throws {
        try await Self.withDatabase(backing) { database in
            let executor = StoreExecutor(database: database)
            let code = await Self.failureCode { try await Self.execute(
                Self.upsertEach,
                readings: Self.badBatch,
                executor
            ) }
            #expect(code == StoreExecutor.Code.missingKeyField)
            #expect(try await database.userTables.listTables().isEmpty)

            let inserted = try await Self.execute(Self.singleInsert, executor)
            #expect(inserted["table"] == "latest")
            let upserted = try await Self.execute(Self.upsertEach, readings: Self.goodBatch, executor)
            #expect(upserted["count"] == 2)
            #expect(try await Self.data("latest", database) == [
                #"{"room":"attic","value":1}"#, #"{"room":"bath","value":2}"#, #"{"room":"hall","value":3}"#,
            ])
        }
    }

    @Test("B: an existing table whose first upsert batch failed takes later upserts", arguments: Backing.allCases)
    func uniqueIndexRolledBack(_ backing: Backing) async throws {
        try await Self.withDatabase(backing) { database in
            let executor = StoreExecutor(database: database)
            _ = try await Self.execute(Self.singleInsert, executor)
            let code = await Self.failureCode { try await Self.execute(
                Self.upsertEach,
                readings: Self.badBatch,
                executor
            ) }
            #expect(code == StoreExecutor.Code.missingKeyField)

            let first = try await Self.execute(Self.upsertEach, readings: Self.goodBatch, executor)
            let second = try await Self.execute(Self.upsertEach, readings: Self.goodBatch, executor)
            #expect(first["row_ids"] == second["row_ids"], "the second batch updates the rows of the first")
            _ = try await Self.execute(["table": "latest", "row": ["room": "porch", "value": 5]], executor)
            #expect(try await Self.data("latest", database).count == 4)
        }
    }

    @Test("C: a first single-row upsert without its key leaves the table writable", arguments: Backing.allCases)
    func singleRowUpsertRolledBack(_ backing: Backing) async throws {
        try await Self.withDatabase(backing) { database in
            let executor = StoreExecutor(database: database)
            let noKey: [String: JSONValue] = [
                "table": "solo", "mode": "upsert", "key_fields": ["room"], "row": ["value": 4],
            ]
            let keyed: [String: JSONValue] = [
                "table": "solo", "mode": "upsert", "key_fields": ["room"], "row": ["room": "bath", "value": 4],
            ]
            let code = await Self.failureCode { try await Self.execute(noKey, executor) }
            #expect(code == ActionError.RunnerCode.invalidConfig)

            let first = try await Self.execute(keyed, executor)
            let second = try await Self.execute(keyed, executor)
            #expect(first["row_id"] == second["row_id"])
            _ = try await Self.execute(["table": "solo", "row": ["room": "hall"]], executor)
            #expect(try await Self.data("solo", database).count == 2)
        }
    }

    @Test("a column grown inside a rolled-back batch is grown again by the next write", arguments: Backing.allCases)
    func columnCacheNotAhead(_ backing: Backing) async throws {
        try await Self.withDatabase(backing) { database in
            let executor = StoreExecutor(database: database)
            var config = Self.upsertEach
            config["row"] = ["room": "{{ item.room }}", "value": "{{ item.value }}", "extra": "{{ item.extra }}"]
            _ = try await Self.execute(config, readings: [["room": "attic", "value": 1, "extra": nil]], executor)

            let bad: JSONValue = [["room": "bath", "value": 2, "extra": "x"], ["value": 4, "extra": nil]]
            let code = await Self.failureCode { try await Self.execute(config, readings: bad, executor) }
            #expect(code == StoreExecutor.Code.missingKeyField)
            let version = try await database.read { db in try StoreExecutor.schemaVersion(db) }
            #expect(!executor.columnCache.columns(of: "user_latest", schemaVersion: version).contains("extra"))

            _ = try await Self.execute(config, readings: [["room": "bath", "value": 2, "extra": "x"]], executor)
            let columns = try await database.userTables.schema(of: "latest").map(\.name)
            #expect(columns.contains("extra"))
            let extras = try await database.read { db in
                try String.fetchAll(db, sql: "SELECT extra FROM user_latest WHERE extra IS NOT NULL")
            }
            #expect(extras == ["x"])
        }
    }

    @Test(
        "Add table from CSV that fails at a row leaves the name free for import and insert",
        arguments: Backing.allCases
    )
    func bulkCreateRolledBack(_ backing: Backing) async throws {
        try await Self.withDatabase(backing) { database in
            let tables = database.userTables
            let columns = [DeclaredColumn(name: "room", type: .text)]
            await #expect(throws: BulkInsertError.rowIsNotAnObject(row: 2, type: "number")) {
                try await tables.createTable("rooms", columns: columns, rows: [["room": "bath"], 5])
            }
            await #expect(throws: UserTableError.tableNotFound("rooms")) {
                try await tables.insert(["room": "hall"], into: "rooms")
            }
            let result = try await tables.importRows(into: "rooms", json: #"[{"room":"bath"}]"#)
            #expect(result.createdTable)
            try await tables.insert(["room": "hall"], into: "rooms")
            #expect(try await Self.data("rooms", database).count == 2)
        }
    }
}
