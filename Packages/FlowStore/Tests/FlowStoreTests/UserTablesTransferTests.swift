import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("UserTables import/export and type inference (Data tab)")
struct UserTablesTransferTests {
    // MARK: CSV

    @Test("CSV fields are quoted only when needed and quotes are doubled")
    func csvField() {
        #expect(CSVFormat.field("plain") == "plain")
        #expect(CSVFormat.field("a,b") == "\"a,b\"")
        #expect(CSVFormat.field("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CSVFormat.field("two\nlines") == "\"two\nlines\"")
        #expect(CSVFormat.field(" padded") == "\" padded\"")
        #expect(CSVFormat.encode([["a", "b"], ["1", "x,y"]]) == "a,b\n1,\"x,y\"")
    }

    @Test("CSV text cells that start like a formula get a single quote; numbers and plain text do not (review 13)")
    func csvCellNeutralizesFormulas() {
        for text in ["=1+1", "+1", "-1", "@SUM(A1)", "\tx", "\rx"] {
            #expect(CSVFormat.cell(.string(text)) == "'" + text)
        }
        #expect(CSVFormat.cell(.string("plain")) == "plain")
        #expect(CSVFormat.cell(.string("a=b")) == "a=b")
        #expect(CSVFormat.cell(.string("")) == "")
        #expect(CSVFormat.cell(-5) == "-5")
        #expect(CSVFormat.cell(.bool(false)) == "false")
        #expect(CSVFormat
            .encode([["=HYPERLINK(\"x\")"].map { CSVFormat.cell(.string($0)) }]) == "\"'=HYPERLINK(\"\"x\"\")\"")
    }

    @Test("a neutralised cell keeps its quote on re-import: the round trip is text, never a formula")
    func neutralisedCellRoundTrip() throws {
        let exported = CSVFormat.encode([["note"], [CSVFormat.cell(.string("=1+1"))]])
        let preview = try ImportPreview.csv(exported)
        #expect(preview.sourceRows == [["note": .string("'=1+1")]])
    }

    @Test("CSV cells: null empty, numbers bare, JSON compact")
    func csvCell() {
        #expect(CSVFormat.cell(.null) == "")
        #expect(CSVFormat.cell(21) == "21")
        #expect(CSVFormat.cell(21.5) == "21.5")
        #expect(CSVFormat.cell(true) == "true")
        #expect(CSVFormat.cell(["b": 1, "a": [1, 2]]) == #"{"a":[1,2],"b":1}"#)
    }

    @Test("CSV parse round-trips quoting, CRLF, BOM and quoted newlines; blank lines are skipped")
    func csvParse() throws {
        let text = "\u{FEFF}name,note\r\n\"Smith, J\",\"said \"\"hi\"\"\"\r\n\nx,\"multi\nline\"\n"
        #expect(try CSVFormat.parse(text) == [["name", "note"], ["Smith, J", "said \"hi\""], ["x", "multi\nline"]])
        let rows = [["a", "b,c"], ["\"q\"", ""]]
        #expect(try CSVFormat.parse(CSVFormat.encode(rows)) == rows)
    }

    @Test("an unterminated quote is reported with its line")
    func csvUnterminated() {
        #expect(throws: CSVFormat.ParseError.unterminatedQuote(line: 2)) {
            try CSVFormat.parse("a,b\n\"open,1\n")
        }
    }

    // MARK: Inference

    @Test("type inference per value and per column")
    func inference() {
        #expect(TypeInference.type(of: "42") == .number)
        #expect(TypeInference.type(of: "-1.5e3") == .number)
        #expect(TypeInference.type(of: "TRUE") == .boolean)
        #expect(TypeInference.type(of: "2026-09-30") == .datetime)
        #expect(TypeInference.type(of: "2026-09-30T18:04:05Z") == .datetime)
        #expect(TypeInference.type(of: #"{"a":1}"#) == .json)
        #expect(TypeInference.type(of: "nan") == .text)
        #expect(TypeInference.type(of: "") == nil)
        #expect(TypeInference.infer(["1", "", "2.5"] as [JSONValue]) == .number, "empty cells say nothing")
        #expect(TypeInference.infer(["1", "true"] as [JSONValue]) == .text, "disagreeing values fall back to text")
        #expect(TypeInference.infer([.null, .null]) == .text)
        #expect(TypeInference.infer([1, 2] as [JSONValue]) == .number)
    }

    @Test("conversion to a type, keeping text that does not convert")
    func conversion() {
        #expect(TypeInference.convert("21.5", to: .number) == 21.5)
        #expect(TypeInference.convert("warm", to: .number) == "warm")
        #expect(TypeInference.convert("1", to: .boolean) == true)
        #expect(TypeInference.convert("2026-09-30", to: .datetime) == "2026-09-30T00:00:00.000Z")
        #expect(TypeInference.convert("  ", to: .text) == nil)
        #expect(TypeInference.convert(#"[1,2]"#, to: .json) == [1, 2])
    }

    @Test("headers become column names")
    func columnNames() {
        #expect(TypeInference.columnName(from: "Temperature (°C)") == "temperature_c")
        #expect(TypeInference.columnName(from: "2nd value") == "c_2nd_value")
        #expect(TypeInference.columnName(from: "***") == "column")
    }

    // MARK: Import

    @Test("CSV preview infers types, renames headers, skips id and keeps created_at")
    func csvPreview() throws {
        let preview = try ImportPreview.csv("""
        id,Room,Temp,Motion,created_at
        7,attic,21.5,true,2026-09-28T10:00:00Z
        8,garage,,false,2026-09-29
        """)
        #expect(preview.columns.map(\.name) == ["room", "temp", "motion"])
        #expect(preview.columns.map(\.type) == [.text, .number, .boolean])
        #expect(preview.skippedColumns == ["id"])
        #expect(preview.createdAt == ["2026-09-28T10:00:00.000Z", "2026-09-29T00:00:00.000Z"])
        #expect(preview.typedRows[0] == ["room": "attic", "temp": 21.5, "motion": true])
        #expect(preview.typedRows[1] == ["room": "garage", "motion": false], "an empty cell leaves the key out")
        #expect(preview.declaredColumns.map(\.name) == ["room", "temp", "motion"])
    }

    @Test("importing into a new table creates it with the inferred columns and keeps created_at")
    func importCreatesTable() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        let result = try await tables.importRows(into: "imported", csv: """
        room,temp,created_at
        attic,21.5,2026-09-28T10:00:00Z
        garage,12,
        """)
        #expect(result == ImportResult(createdTable: true, insertedRows: 2))
        let schema = try await tables.schema(of: "imported")
        #expect(schema.filter(\.isGenerated).map(\.name) == ["room", "temp"])
        let page = try await tables.rows(
            in: "imported",
            filters: [RowFilter(column: "temp", op: .gt, value: "20")],
            sort: [],
            page: PageRequest()
        )
        #expect(page.rows.count == 1)
        let created = try #require(page.columns.firstIndex { $0.name == "created_at" })
        #expect(page.rows[0].values[created] == "2026-09-28T10:00:00.000Z")
    }

    @Test("JSON export re-imports through the export shape")
    func jsonRoundTrip() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("a", columns: [DeclaredColumn(name: "n", type: .number)])
        try await tables.insert(["n": 1, "tags": ["x"]], into: "a")
        try await tables.insert(["n": 2], into: "a")
        let json = try await tables.exportJSON(table: "a")
        let preview = try ImportPreview.json(json)
        #expect(preview.columns.map(\.name) == ["n", "tags"])
        #expect(preview.columns.map(\.type) == [.number, .json])
        #expect(preview.createdAt.allSatisfy { $0 != nil })
        let result = try await tables.importRows(into: "a", preview: preview)
        #expect(result == ImportResult(createdTable: false, insertedRows: 2))
        #expect(try await tables.rows(in: "a").totalCount == 4)
    }

    @Test("a JSON import that is not valid JSON throws and writes nothing")
    func badJSON() async throws {
        let tables = try AppDatabase.inMemory().userTables
        await #expect(throws: (any Error).self) { try await tables.importRows(into: "x", json: "[{") }
        #expect(try await tables.listTables().isEmpty)
    }

    // MARK: Export

    @Test("CSV export: built-ins, declared columns, then other keys; filtered export honours the query")
    func csvExport() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("t", columns: [DeclaredColumn(name: "room", type: .text)])
        try await tables.insert(["room": "attic", "note": "a, b", "id": 9], into: "t")
        try await tables.insert(["room": "garage"], into: "t")
        let all = try await tables.exportCSV(table: "t")
        let rows = try CSVFormat.parse(all)
        #expect(rows[0] == ["id", "created_at", "updated_at", "room", "data.id", "note"])
        #expect(rows[1][3...] == ["attic", "9", "a, b"])
        #expect(rows[2][3...] == ["garage", "", ""])
        let filtered = try await tables.exportCSV(
            table: "t", query: RowQuery(filters: [RowFilter(column: "room", op: .equals, value: "garage")])
        )
        #expect(try CSVFormat.parse(filtered).count == 2)
    }
}
