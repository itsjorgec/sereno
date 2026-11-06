// ValueRoundTripTests — review F finding 3 (D-106): a value the header menu lists selects exactly its rows when it is
// ticked alone, for Device events values of every JSON shape and for JSON-looking text in a user table.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Value lists round trip: every listed value selects its rows")
struct ValueRoundTripTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000)

    /// One of each shape the device log stores, each logged twice, some as `previous` too.
    private static let shapes: [JSONValue] = [
        .number(21.5), .number(80), .number(9_007_199_254_740_992), .number(1e16),
        .string("on"), .string("on/off"), .string("{\"a\":1}"), .string("[1,2]"), .string("É"),
        .bool(true), .bool(false), .null,
        .object(["hue": .number(120), "saturation": .number(50), "brightness": .number(80)]),
        .object(["b": .number(2), "a": .number(1), "f": .number(6), "e": .number(5), "d": .number(4), "c": .number(3)]),
        .object(["outer": .object(["z": .array([.number(1), .string("a/b")]), "a": .null]), "path": .string("x/y")]),
        .array([.number(1), .string("a/b"), .bool(false)]),
        .array([.object(["k": .string("v/w")]), .array([])]),
    ]

    private func makeLog() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        let log = DeviceLogRepository(database: database)
        var entries: [DeviceLogEntry] = []
        for (index, value) in (Self.shapes + Self.shapes).enumerated() {
            entries.append(DeviceLogEntry(
                deviceID: "device-\(index % 3)", capability: "cap", value: value,
                previous: index.isMultiple(of: 2) ? Self.shapes[(index / 2) % Self.shapes.count] : nil, kind: .state,
                observedAt: Self.anchor.addingTimeInterval(Double(index))
            ))
        }
        try await log.append(entries)
        return database
    }

    private func count(_ database: AppDatabase, _ filter: RowFilter) async throws -> Int {
        let view = BuiltInTable.deviceEvents
        let statement = try BuiltInTable.countSQL(
            view: view, columns: BuiltInTable.columns(of: view), query: RowQuery(filters: [filter]), now: Self.anchor
        )
        let result = try await database.userTables.query(sql: statement.sql, arguments: statement.arguments, limit: 1)
        return result.rows.first?.first?.intValue ?? -1
    }

    @Test("Device events: every value and previous the list shows, ticked alone, selects exactly its rows")
    func deviceEvents() async throws {
        let database = try await makeLog()
        let view = BuiltInTable.deviceEvents
        let columns = BuiltInTable.columns(of: view)
        let total = 2 * Self.shapes.count
        for column in ["value", "previous"] {
            // The path `DataModel.valueList` takes for a built-in table.
            let statement = try BuiltInTable.distinctSQL(
                view: view, columns: columns, column: column,
                request: DistinctValuesRequest(query: RowQuery(), now: Self.anchor)
            )
            let result = try await database.userTables.query(
                sql: statement.sql, arguments: statement.arguments, limit: RowListSQL.listLimit
            )
            let list = RowListSQL.values(from: result.rows, type: .text)
            // Every shape once; for previous, a JSON null previous is stored as no previous, so it joins "(Empty)".
            #expect(list.values.count == Self.shapes.count, "\(column)")
            #expect(list.values.reduce(0) { $0 + $1.count } == total, "\(column)")
            for entry in list.values {
                let label = "\(column) \(entry.value ?? "(Empty)")"
                let any = try await count(database, RowFilter(column: column, op: .isAnyOf, values: [entry.value]))
                #expect(any == entry.count, "\(label)")
                let none = try await count(database, RowFilter(column: column, op: .isNoneOf, values: [entry.value]))
                #expect(none == total - entry.count, "\(label)")
            }
            // Each object's key is the stored text itself: sorted keys, slashes as written.
            let keys = list.values.compactMap(\.value)
            #expect(keys.contains("{\"brightness\":80,\"hue\":120,\"saturation\":50}"), "\(column)")
            #expect(keys.contains("[1,\"a/b\",false]"), "\(column)")
        }
    }

    @Test("a user table's JSON-looking text, ticked alone, selects exactly its rows")
    func jsonLookingText() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("probe", columns: [DeclaredColumn(name: "payload", type: .text)])
        let texts: [JSONValue] = [
            .string("{\"d\":4,\"c\":3,\"b\":1,\"a\":2,\"e\":5,\"f\":6}"), .string("[1,\"a/b\"]"), .string("a/b"),
            .string("{\"d\": 4}"), .object(["z": .number(1), "y": .number(2), "x": .number(3), "w": .number(4)]),
            .array([.string("p/q")]), .string("[1,\"a\\/b\"]"),
        ]
        for text in texts + texts {
            _ = try await tables.insert(.object(["payload": text]), into: "probe")
        }
        let now = Self.anchor
        let list = try await tables.distinctValues(in: "probe", column: "payload", now: now)
        #expect(list.values.count == texts.count)
        for entry in list.values {
            let filter = RowFilter(column: "payload", op: .isAnyOf, values: [entry.value])
            let page = try await tables.rows(
                in: "probe", query: RowQuery(filters: [filter]), page: PageRequest(limit: 100), now: now
            )
            #expect(page.rows.count == entry.count && entry.count == 2, "\(entry.value ?? "(Empty)")")
        }
    }
}
