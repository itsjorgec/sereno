import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// Store `each`: one row per element, one transaction (ADR 0033 §4).
@Suite("StoreExecutor each")
struct StoreExecutorEachTests {
    /// Three readings shaped like a Device Action `get` in list form: the second one failed (`value: null`).
    private static let readings: JSONValue = [
        [
            "device": ["id": "d1", "name": "Bath", "room": "Bath", "type": "sensor"],
            "value": 61.26, "observed_at": "2026-11-05T10:00Z", "error": nil,
        ],
        [
            "device": ["id": "d2", "name": "Bedroom", "room": "Bedroom", "type": "sensor"],
            "value": nil, "observed_at": "2026-11-05T10:00Z",
            "error": ["code": "device_unreachable", "message": "The device did not answer."],
        ],
        [
            "device": ["id": "d3", "name": "Hall", "room": "Hall", "type": "sensor"],
            "value": 44, "observed_at": "2026-11-05T10:01Z", "error": nil,
        ],
    ]

    /// The sampler row of the accepted read-action spec (ADR 0033 §4, no `stale` column).
    private static let samplerRow: JSONValue = [
        "device_id": "{{ item.device.id }}", "device": "{{ item.device.name }}",
        "room": "{{ item.device.room }}", "value": "{{ item.value | round: 1 }}",
        "observed_at": "{{ item.observed_at }}",
    ]

    private static func sampler(each: JSONValue = "{{ get_humidity.readings }}") -> [String: JSONValue] {
        ["table": "humidity", "each": each, "row": samplerRow]
    }

    /// Runs a `store` action with `config`; `context` is merged over a `get_humidity` output holding `readings`.
    private func execute(
        _ config: [String: JSONValue],
        readings: JSONValue = StoreExecutorEachTests.readings,
        context extra: [String: JSONValue] = [:],
        database: AppDatabase
    ) async throws -> JSONValue {
        let action = Action(slug: "store_humidity", type: .store, name: "Store humidity", config: config)
        let flow = Flow(slug: "sampler", name: "Sampler", actions: [action])
        var context: [String: JSONValue] = [
            "get_humidity": ["readings": readings],
            "trigger": ["source": "schedule"],
            "credentials": ["api_key": CredentialPlaceholder.placeholder(for: "api_key")],
        ]
        context.merge(extra) { _, new in new }
        let input = ExecutionInput(
            flow: flow,
            action: action,
            event: [:],
            context: context,
            run: Run(flowID: flow.id, flowVersion: 1, startedAt: instant()),
            attempt: 1
        )
        return try await StoreExecutor(database: database).execute(input).output
    }

    private func data(_ table: String, _ database: AppDatabase) async throws -> [String] {
        try await database.read { db in
            try String.fetchAll(db, sql: "SELECT data FROM \"user_\(table)\" ORDER BY id")
        }
    }

    /// The ActionError `body` throws, or `nil` (recording an issue) when it throws nothing or something else.
    private func actionError(_ body: () async throws -> JSONValue) async -> ActionError? {
        do {
            _ = try await body()
            Issue.record("expected an ActionError")
        } catch let error as ActionError {
            return error
        } catch {
            Issue.record("expected an ActionError, got \(type(of: error))")
        }
        return nil
    }

    @Test("one row per element with item bound; output adds row_ids and count, row_id is the last")
    func oneRowPerElement() async throws {
        let database = try AppDatabase.inMemory()
        let output = try await execute(Self.sampler(), database: database)
        #expect(output["table"] == "humidity")
        #expect(output["row_ids"] == [1, 2, 3])
        #expect(output["count"] == 3)
        #expect(output["row_id"] == 3)
        let insertedAt = try #require(output["inserted_at"]?.stringValue)
        #expect(StoreTimestamp.date(from: insertedAt) != nil)
        #expect(Set(output.objectValue?.keys.map(\.self) ?? []) == [
            "table",
            "row_id",
            "inserted_at",
            "row_ids",
            "count",
        ])
        #expect(try await data("humidity", database) == [
            #"{"device":"Bath","device_id":"d1","observed_at":"2026-11-05T10:00Z","room":"Bath","value":61.3}"#,
            #"{"device":"Bedroom","device_id":"d2","observed_at":"2026-11-05T10:00Z","room":"Bedroom","value":null}"#,
            #"{"device":"Hall","device_id":"d3","observed_at":"2026-11-05T10:01Z","room":"Hall","value":44}"#,
        ])

        let again = try await execute(Self.sampler(), database: database)
        #expect(again["row_ids"] == [4, 5, 6], "a second run appends")
    }

    @Test("a failed reading's {{ item.value | round: 1 }} stores NULL in the value column, also when it comes first")
    func nullValueStoresNull() async throws {
        let database = try AppDatabase.inMemory()
        let elements = Self.readings.arrayValue ?? []
        // The failed reading first: the table is created without a `value` column and the next row grows it.
        _ = try await execute(Self.sampler(), readings: [elements[1], elements[0]], database: database)
        let values = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT value FROM user_humidity ORDER BY id").map { $0["value"] as Double? }
        }
        #expect(values == [nil, 61.3])
        let nulls = try await database.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM user_humidity WHERE value IS NULL")
        }
        #expect(nulls == 1)
        let average = try await database.read { db in
            try Double.fetchOne(db, sql: "SELECT avg(value) FROM user_humidity")
        }
        #expect(average == 61.3, "aggregates skip the NULL on their own")
    }

    @Test("a row that fails to render on the third element writes nothing and names the index")
    func renderFailureIsAtomic() async throws {
        let database = try AppDatabase.inMemory()
        var row = Self.samplerRow.objectValue ?? [:]
        row["value"] = "{{ item.value + 1 }}"
        let readings: JSONValue = [["value": 1], ["value": 2], ["value": "high"]]
        do {
            _ = try await execute(
                ["table": "humidity", "each": "{{ get_humidity.readings }}", "row": .object(row)],
                readings: readings,
                database: database
            )
            Issue.record("expected a TemplateError")
        } catch let error as TemplateError {
            #expect(error.code == .typeMismatch)
            #expect(error.message.hasPrefix("each[2]: "), "\(error.message)")
            #expect(!error.message.contains("high"), "messages never echo row contents")
        }
        #expect(try await database.userTables.listTables().isEmpty, "no table, no row")
    }

    @Test("a database failure on the third row rolls back the first two (one transaction)")
    func writeFailureIsAtomic() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "latest", "mode": "upsert", "key_fields": ["room"], "each": "{{ get_humidity.readings }}",
            "row": ["room": "{{ item.room }}", "value": "{{ item.value }}"],
        ]
        _ = try await execute(config, readings: [["room": "attic", "value": 1]], database: database)
        let readings: JSONValue = [["room": "bath", "value": 2], ["room": "hall", "value": 3], ["value": 4]]
        let error = await actionError { try await execute(config, readings: readings, database: database) }
        #expect(error == ActionError(
            code: "missing_key_field",
            message: "each[2]: The row has no value for key field “room”."
        ))
        #expect(try await data("latest", database) == [#"{"room":"attic","value":1}"#])

        let fresh = try AppDatabase.inMemory()
        _ = await actionError { try await execute(config, readings: readings, database: fresh) }
        #expect(try await fresh.userTables.listTables().isEmpty, "the table created by the first row rolled back")
    }

    @Test("upsert with each matches every element on key_fields; a later element wins")
    func upsertEach() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "latest", "mode": "upsert", "key_fields": ["device_id"], "each": "{{ get_humidity.readings }}",
            "row": ["device_id": "{{ item.device.id }}", "value": "{{ item.value }}"],
        ]
        let output = try await execute(config, database: database)
        #expect(output["row_ids"] == [1, 2, 3])
        let readings: JSONValue = [
            ["device": ["id": "d3"], "value": 50], ["device": ["id": "d3"], "value": 51], [
                "device": ["id": "d9"],
                "value": 9,
            ],
        ]
        let second = try await execute(config, readings: readings, database: database)
        // AUTOINCREMENT spends an id on every upsert that conflicted, so only the order of new ids is fixed.
        let ids = (second["row_ids"]?.arrayValue ?? []).compactMap(\.intValue)
        #expect(ids.count == 3 && ids[0] == 3 && ids[1] == 3 && ids[2] > 3, "\(ids)")
        #expect(second["count"] == 3, "count is the number of rows written, duplicates included")
        #expect(try await data("latest", database) == [
            #"{"device_id":"d1","value":61.26}"#,
            #"{"device_id":"d2","value":null}"#,
            #"{"device_id":"d3","value":51}"#,
            #"{"device_id":"d9","value":9}"#,
        ])
    }

    @Test("more than 1 000 elements is each_too_long and writes nothing; 1 000 is fine")
    func cap() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "many", "each": "{{ get_humidity.readings }}", "row": ["n": "{{ item }}"],
        ]
        let tooMany = JSONValue.array((0 ... StoreConfig.eachLimit).map { .number(Double($0)) })
        let error = await actionError { try await execute(config, readings: tooMany, database: database) }
        #expect(error?.code == "each_too_long")
        #expect(error?.message == "each gave 1001 elements; one Store writes at most 1000 rows.")
        #expect(try await database.userTables.listTables().isEmpty)

        let enough = JSONValue.array((1 ... StoreConfig.eachLimit).map { .number(Double($0)) })
        let output = try await execute(config, readings: enough, database: database)
        #expect(output["count"] == 1000)
        #expect(output["row_id"] == 1000)
    }

    @Test("each that renders to something other than an array is each_not_array", arguments: [
        JSONValue.string("{{ get_humidity }}"),
        "{{ get_humidity.readings[0].device.name }}",
        "{{ get_humidity.missing }}",
    ])
    func notAnArray(each: JSONValue) async throws {
        let database = try AppDatabase.inMemory()
        let error = await actionError { try await execute(Self.sampler(each: each), database: database) }
        #expect(error?.code == "each_not_array")
        #expect(error?.message.hasPrefix("each must render to an array; it rendered to ") == true)
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("an empty array writes nothing, creates no table, and emits row_ids [], count 0, row_id null")
    func emptyArray() async throws {
        let database = try AppDatabase.inMemory()
        let output = try await execute(Self.sampler(), readings: [], database: database)
        #expect(output == [
            "table": "humidity", "row_id": nil, "inserted_at": nil, "row_ids": [], "count": 0,
        ])
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("the row sees the Flow context too, and item wins over a root of that name only inside row")
    func itemScope() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "scoped", "each": "{{ item.list }}",
            "row": ["n": "{{ item }}", "source": "{{ trigger.source }}"],
        ]
        // A legacy document whose action is called `item` (a reserved slug since ADR 0022 §6): `each` reads it,
        // the row sees the element, as `map:`/`filter:` do.
        let output = try await execute(config, context: ["item": ["list": [7, 8]]], database: database)
        #expect(output["count"] == 2)
        #expect(output["item"] == nil, "item is not part of the output")
        #expect(try await data("scoped", database) == [
            #"{"n":7,"source":"schedule"}"#,
            #"{"n":8,"source":"schedule"}"#,
        ])
    }

    @Test("a credential in one element's row is credential_in_row with that index, and nothing is written")
    func credentialInElement() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = [
            "table": "secrets", "each": "{{ get_humidity.readings }}",
            "row": ["value": "{{ item }}"],
        ]
        let readings: JSONValue = ["fine", CredentialPlaceholder.placeholder(for: "api_key")]
        let error = await actionError { try await execute(config, readings: readings, database: database) }
        #expect(error == ActionError(
            code: "credential_in_row",
            message: "each[1]: row.value holds a credential; credentials cannot be stored in a table."
        ))
        #expect(try await database.userTables.listTables().isEmpty)
    }

    @Test("a later element's new scalar key grows the table in the same transaction")
    func growthAcrossElements() async throws {
        let database = try AppDatabase.inMemory()
        let config: [String: JSONValue] = ["table": "grow", "each": "{{ get_humidity.readings }}", "row": "{{ item }}"]
        _ = try await execute(config, readings: [["a": 1], ["a": 2, "b": "x"]], database: database)
        let columns = try await database.userTables.listTables().first?.declaredColumns
        #expect(columns == [DeclaredColumn(name: "a", type: .number), DeclaredColumn(name: "b", type: .text)])
    }

    @Test("without each the output document is exactly the one-row one, byte for byte")
    func withoutEachUnchanged() async throws {
        let database = try AppDatabase.inMemory()
        let plain: [String: JSONValue] = ["table": "one", "row": ["room": "{{ trigger.source }}"]]
        let output = try await execute(plain, database: database)
        let stamp = try #require(output["inserted_at"]?.stringValue)
        #expect(output == ["table": "one", "row_id": 1, "inserted_at": .string(stamp)])
        #expect(output.description == #"{"inserted_at":"\#(stamp)","row_id":1,"table":"one"}"#)

        var cleared = plain
        cleared["each"] = nil
        cleared.updateValue(.null, forKey: "each")
        let second = try await execute(cleared, database: database)
        #expect(
            Set(second.objectValue?.keys.map(\.self) ?? []) == ["table", "row_id", "inserted_at"],
            "null each is absent"
        )
        var blank = plain
        blank["each"] = "  "
        let third = try await execute(blank, database: database)
        #expect(third["row_ids"] == nil, "blank each is absent")
        #expect(try await data("one", database).count == 3)
    }
}
