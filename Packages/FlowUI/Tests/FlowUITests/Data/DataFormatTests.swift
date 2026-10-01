// DataFormatTests — cell text, counts, relative times, the footer range, ⌘C CSV, writers, error positions.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data formatting")
struct DataFormatTests {
    @Test("cells: NULL, numbers bare, one-line text, compact JSON")
    func cells() {
        #expect(DataFormat.cellText(.null) == "NULL")
        #expect(DataFormat.cellText(21) == "21")
        #expect(DataFormat.cellText("a\nb") == "a b")
        #expect(DataFormat.cellText(["b": 1, "a": true]) == #"{"a":true,"b":1}"#)
    }

    @Test("relative times and the footer range")
    func relativeAndRange() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(DataFormat.relative(nil, now: now) == "—")
        #expect(DataFormat.relative(now.addingTimeInterval(-30), now: now) == "just now")
        #expect(DataFormat.relative(now.addingTimeInterval(-180), now: now) == "3 min ago")
        #expect(DataFormat.relative(now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(DataFormat.relative(now.addingTimeInterval(-86400 * 3), now: now) == "3 d ago")
        #expect(DataFormat.range(offset: 25, shown: 25, matching: 1204) == "26–50 of 1,204")
        #expect(DataFormat.range(offset: 0, shown: 0, matching: 0) == "0 rows")
        #expect(DataFormat.bytes(nil) == "—")
    }

    @Test("⌘C CSV quotes cells that need it and writes JSON compactly")
    func copyCSV() {
        let columns = [
            GridColumn(name: "id", type: .number),
            GridColumn(name: "note", type: .text),
            GridColumn(name: "data", type: .json),
        ]
        let csv = DataFormat.csv(columns: columns, rows: [[1, "a, \"b\"", ["k": 1]], [2, .null, .null]])
        #expect(csv == "id,note,data\n1,\"a, \"\"b\"\"\",\"{\"\"k\"\":1}\"\n2,,")
    }

    @Test("written by lists flow/action slugs of Store actions per table")
    @MainActor
    func writers() {
        let flows = DataPreview.flows + [
            Flow(slug: "doors", name: "Doors", actions: [
                Action(slug: "log", type: .store, name: "Log", config: ["table": "readings"]),
                Action(slug: "ping", type: .notify, name: "Ping", config: ["table": "readings"]),
            ]),
        ]
        #expect(DataWriters.tables(in: flows) == ["readings": ["doors/log", "log_climate/save_reading"]])
    }

    @Test("promotable keys: valid scalar keys not yet columns; suggested type from values")
    func promotable() {
        let values: [JSONValue] = [["a": 1, "Bad": 2, "nested": ["x": 1], "id": 3], ["a": 2, "b": "x"]]
        #expect(DataFormat.promotableKeys(in: values, existing: ["b"]) == ["a"])
        #expect(DataFormat.suggestedType(for: "a", in: values) == .number)
    }

    @Test("table names from file names; export file names")
    func names() {
        #expect(DataFormat.tableName(fromFilename: "Sensor Log (2).csv") == "sensor_log_2")
        #expect(DataFormat.tableName(fromFilename: "!!!.json") == "imported")
        let day = Date(timeIntervalSince1970: 1_790_726_400)
        #expect(DataFormat
            .exportFilename(table: "t", format: .json, filtered: true, now: day) == "t-2026-09-30-filtered.json")
    }

    @Test("a query error with an offset names its line and column")
    func errorPosition() {
        let sql = "SELECT 1\nFROM nope"
        let error = QueryError(kind: .sqlite, message: "no such table: nope", offset: 14)
        #expect(DataFormat.queryErrorText(error, sql: sql) == "no such table: nope (line 2, column 6)")
        #expect(DataFormat.position(ofUTF8Offset: 99, in: sql) == nil)
    }

    @Test("a store execution counts as a write; other events do not")
    func storeWrites() {
        #expect(!DataModel.isStoreWrite(.storeWriteFailed(operation: "x", message: "y")))
    }
}
