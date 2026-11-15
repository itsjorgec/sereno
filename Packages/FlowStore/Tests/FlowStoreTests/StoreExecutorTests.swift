import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("StoreExecutor")
struct StoreExecutorTests {
    /// Runs a `store` action with `config` against `database`, with `build_reading` in the context.
    private func execute(
        _ config: [String: JSONValue],
        reading: JSONValue = ["room": "living", "temperature_c": 21.5],
        database: AppDatabase
    ) async throws -> JSONValue {
        let action = Action(slug: "store_reading", type: .store, name: "Store reading", config: config)
        let flow = Flow(slug: "readings", name: "Readings", actions: [action])
        let input = ExecutionInput(
            flow: flow,
            action: action,
            event: reading,
            context: [
                "build_reading": reading,
                "credentials": ["api_key": CredentialPlaceholder.placeholder(for: "api_key")],
            ],
            run: Run(flowID: flow.id, flowVersion: 1, startedAt: instant()),
            attempt: 1
        )
        return try await StoreExecutor(database: database).execute(input).output
    }

    private func rows(_ table: String, _ database: AppDatabase) async throws -> [String] {
        try await database.read { db in
            try String.fetchAll(db, sql: "SELECT data FROM \"user_\(table)\" ORDER BY id")
        }
    }

    @Test("insert creates the table from the first row's scalar keys and emits table, row_id, inserted_at")
    func insertCreatesTable() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "living_room_readings",
            "mode": "insert",
            "row": "{{ build_reading }}",
        ]
        let reading: JSONValue = ["room": "living", "temperature_c": 21.5, "motion": true, "tags": ["a"], "note": nil]
        let output = try await execute(config, reading: reading, database: database)
        #expect(output["table"] == "living_room_readings")
        #expect(output["row_id"] == 1)
        let insertedAt = try #require(output["inserted_at"]?.stringValue)
        #expect(StoreTimestamp.date(from: insertedAt) != nil)

        let second = try await execute(config, database: database)
        #expect(second["row_id"] == 2)
        let tables = try await database.userTables.listTables()
        #expect(tables.map(\.name) == ["living_room_readings"])
        #expect(tables.first?.rowCount == 2)
        #expect(tables.first?.declaredColumns == [
            DeclaredColumn(name: "motion", type: .boolean),
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "temperature_c", type: .number),
        ], "arrays, objects and nulls stay nested in data (PRD §9.3)")
    }

    @Test("mode defaults to insert, and an object row renders its templated members")
    func objectRowTemplates() async throws {
        let database = try AppDatabase.inMemory()
        _ = try await execute(
            ["table": "log", "row": ["room": "{{ build_reading.room }}", "fixed": 1]],
            database: database
        )
        #expect(try await rows("log", database) == [#"{"fixed":1,"room":"living"}"#])
    }

    @Test("a second upsert with the same key updates the row in place (PRD §7.2 A6)")
    func upsertUpdatesInPlace() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "latest", "mode": "upsert", "key_fields": ["room"], "row": "{{ build_reading }}",
        ]
        let first = try await execute(config, reading: ["room": "living", "temperature_c": 21.5], database: database)
        let second = try await execute(config, reading: ["room": "living", "temperature_c": 23], database: database)
        let other = try await execute(config, reading: ["room": "attic", "temperature_c": 30], database: database)
        #expect(first["row_id"] == 1)
        #expect(second["row_id"] == 1)
        #expect(other["row_id"] != first["row_id"])
        #expect(try await rows("latest", database) == [
            #"{"room":"living","temperature_c":23}"#,
            #"{"room":"attic","temperature_c":30}"#,
        ])
        let indexes = try await database.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'user_latest'"
            )
        }
        #expect(indexes.contains("user_latest__room__key"))
    }

    @Test("an upsert key field that is not a generated column is invalid_config naming it")
    func keyFieldNotAColumn() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "latest", "mode": "upsert", "key_fields": ["sensor"], "row": "{{ build_reading }}",
        ]
        await #expect(throws: ActionError(
            code: "invalid_config",
            message: "key_fields: “sensor” is not a column of table “latest”. "
                + "Key fields must be top-level scalar fields of the table's first row, or promoted columns."
        )) {
            try await execute(config, database: database)
        }
        #expect(try await database.userTables.listTables().isEmpty, "one transaction: the new table rolled back too")
    }

    @Test("an upsert row without a key value is missing_key_field")
    func missingKeyValue() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "latest", "mode": "upsert", "key_fields": ["room"], "row": "{{ build_reading }}",
        ]
        _ = try await execute(config, database: database)
        await #expect(throws: ActionError(
            code: "missing_key_field",
            message: "The row has no value for key field “room”."
        )) {
            try await execute(config, reading: ["temperature_c": 1], database: database)
        }
    }

    @Test("existing duplicate key values are duplicate_key")
    func duplicateKeys() async throws {
        let database = try AppDatabase.inMemory()
        let insert: [String: JSONValue] = ["table": "latest", "row": "{{ build_reading }}"]
        _ = try await execute(insert, database: database)
        _ = try await execute(insert, database: database)
        var upsert = insert
        upsert["mode"] = "upsert"
        upsert["key_fields"] = ["room"]
        await #expect(throws: ActionError.self) {
            try await execute(upsert, database: database)
        }
        do {
            _ = try await execute(upsert, database: database)
        } catch let error as ActionError {
            #expect(error.code == "duplicate_key")
        }
    }

    @Test("a credential placeholder anywhere in the rendered row is credential_in_row (ADR 0023 §2)", arguments: [
        JSONValue.string("{{ credentials.api_key }}"),
        ["nested": ["key": "{{ credentials.api_key }}"]],
        ["list": ["ok", "token={{ credentials.api_key }}"]],
    ])
    func credentialRejected(row: JSONValue) async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = ["table": "secrets", "row": row.objectValue == nil ? ["value": row] : row]
        do {
            _ = try await execute(config, database: database)
            Issue.record("expected credential_in_row")
        } catch let error as ActionError {
            #expect(error.code == "credential_in_row")
            #expect(error.message.contains("$credential") == false, "messages never echo the value")
        }
        #expect(try await database.userTables.listTables().isEmpty, "nothing reached SQLite")
    }

    @Test("invalid configs are rejected with invalid_config before any write", arguments: [
        ["row": ["a": 1]],
        ["table": "Bad Name", "row": ["a": 1]],
        ["table": "t"],
        ["table": "t", "row": ["a": 1], "mode": "replace"],
        ["table": "t", "row": ["a": 1], "mode": "upsert"],
        ["table": "t", "row": ["a": 1], "mode": "upsert", "key_fields": []],
        ["table": "t", "row": ["a": 1], "mode": "upsert", "key_fields": ["id"]],
        ["table": "t", "row": ["a": 1], "mode": "upsert", "key_fields": [3]],
    ] as [[String: JSONValue]])
    func invalidConfig(config: [String: JSONValue]) async throws {
        let database = try AppDatabase.inMemory()
        do {
            _ = try await execute(config, database: database)
            Issue.record("expected invalid_config")
        } catch let error as ActionError {
            #expect(error.code == "invalid_config", "\(error.message)")
        }
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("a row that renders to a non-object is row_not_object")
    func rowNotObject() async throws {
        let database = try AppDatabase.inMemory()
        do {
            _ = try await execute(["table": "t", "row": "{{ build_reading.room }}"], database: database)
            Issue.record("expected row_not_object")
        } catch let error as ActionError {
            #expect(error.code == "row_not_object")
        }
    }

    @Test("a template error propagates as TemplateError for the runner to map (ADR 0023 §3)")
    func templateError() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: TemplateError.self) {
            try await execute(["table": "t", "row": "{{ build_reading. }}"], database: database)
        }
    }
}
