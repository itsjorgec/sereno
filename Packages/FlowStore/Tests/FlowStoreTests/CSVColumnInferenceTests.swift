// CSVColumnInferenceTests — Add table from CSV (D-74): RFC 4180 decode, column names and types inferred from the
// file, cell conversion, and the one-transaction bulk insert with its cap.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("CSV decode, column inference and bulk insert (D-74)")
struct CSVColumnInferenceTests {
    // MARK: Decode

    @Test("decode: quotes, doubled quotes, embedded newline, CRLF, BOM, blank lines, trailing newline")
    func decode() throws {
        let text = "\u{FEFF}name,note\r\n\"Smith, J\",\"said \"\"hi\"\"\"\r\n\r\nx,\"multi\r\nline\"\r\n"
        let table = try CSVFormat.decode(text)
        #expect(table.header == ["name", "note"])
        #expect(table.rows == [["Smith, J", "said \"hi\""], ["x", "multi\r\nline"]])
        #expect(try CSVFormat.decode("a,b\n1,2").rows == [["1", "2"]], "no final newline")
        #expect(try CSVFormat.decode("a,b\r1,\r").rows == [["1", ""]], "lone CR and a trailing empty field")
        #expect(try CSVFormat.decode("température,ü\né,\"ß\"\n").rows == [["é", "ß"]], "non-ASCII survives")
        #expect(try CSVFormat.decode("a\n").rows.isEmpty, "header only")
    }

    @Test("decode errors: ragged row with its row and line, empty input, unterminated quote, row cap")
    func decodeErrors() {
        #expect(throws: CSVFormat.ParseError.raggedRow(row: 2, line: 4, expected: 2, found: 3)) {
            try CSVFormat.decode("a,b\n1,\"x\ny\"\n3,4,5\n")
        }
        #expect(throws: CSVFormat.ParseError.empty) { try CSVFormat.decode("") }
        #expect(throws: CSVFormat.ParseError.empty) { try CSVFormat.decode("\u{FEFF}\n\r\n") }
        #expect(throws: CSVFormat.ParseError.unterminatedQuote(line: 2)) { try CSVFormat.decode("a\n\"open\n") }
        #expect(throws: CSVFormat.ParseError.tooManyRows(limit: 2)) { try CSVFormat.decode("a\n1\n2\n3\n", maxRows: 2) }
        #expect(CSVFormat.ParseError.raggedRow(row: 2, line: 4, expected: 2, found: 3).description
            == "Row 2 (line 4) has 3 fields; the header has 2.")
    }

    // MARK: Inference

    @Test("types: number, boolean, datetime, text; mixed is text; leading zeros stay text")
    func types() {
        #expect(CSVColumnInference.type(of: ["1", "-2.5", "3e2", "+4"]) == .number)
        #expect(CSVColumnInference.type(of: ["true", "No", "YES", "false"]) == .boolean)
        #expect(CSVColumnInference.type(of: ["0", "1", "1"]) == .boolean, "0/1 only is boolean")
        #expect(CSVColumnInference.type(of: ["0", "1", "2"]) == .number)
        #expect(CSVColumnInference.type(of: ["2026-11-04", "2026-11-04T08:30:00Z"]) == .datetime)
        #expect(CSVColumnInference.type(of: ["1", "two"]) == .text)
        #expect(CSVColumnInference.type(of: ["yes", "2"]) == .text)
        #expect(CSVColumnInference.type(of: ["02139", "10001"]) == .text)
        #expect(CSVColumnInference.type(of: ["0x1A", "inf", "nan"]) == .text)
        #expect(CSVColumnInference.type(of: ["", " "]) == .text)
    }

    @Test("infer: names, de-dup, reserved names, nullable, examples, sample limit")
    func infer() {
        let header = ["Temp (°C)", "value", "Value", "id", "created_at", "", "2nd"]
        let rows = [
            ["21.5", "a", "b", "1", "x", "", "y"],
            ["", "a", "c", "2", "x", "", "y"],
            ["22", "a", "d", "3", "x", "", "y"],
        ]
        let columns = CSVColumnInference.infer(header: header, rows: rows)
        #expect(columns.map(\.name) == [
            "temp_c",
            "value",
            "value_2",
            "id_value",
            "created_at_value",
            "column",
            "c_2nd",
        ])
        #expect(columns
            .allSatisfy { SQLIdentifier.isValid($0.name) && !UserTables.reservedColumnNames.contains($0.name) })
        #expect(columns[0].type == .number && columns[0].nullable)
        #expect(columns[0].examples == ["21.5", "22"])
        #expect(columns[1].examples == ["a"] && !columns[1].nullable)
        #expect(columns[2].examples == ["b", "c", "d"])
        #expect(columns[3].type == .number)
        #expect(columns[5].nullable && columns[5].type == .text)
        let sampled = CSVColumnInference.infer(header: ["n"], rows: [["5"], ["x"]], sampleLimit: 1)
        #expect(sampled[0].type == .number, "only the sample decides")
    }

    @Test("value: conversion per type, empty is null, failures throw")
    func value() throws {
        #expect(try CSVColumnInference.value(" 42 ", as: .number) == .number(42))
        #expect(try CSVColumnInference.value("007", as: .number) == .number(7), "an override accepts leading zeros")
        #expect(try CSVColumnInference.value("Yes", as: .boolean) == .bool(true))
        #expect(try CSVColumnInference.value("0", as: .boolean) == .bool(false))
        #expect(try CSVColumnInference.value("2026-11-04", as: .datetime) == .string("2026-11-04T00:00:00.000Z"))
        #expect(try CSVColumnInference.value(" a ", as: .text) == .string(" a "))
        #expect(try CSVColumnInference.value(#"{"a":1}"#, as: .json) == .object(["a": 1]))
        #expect(try CSVColumnInference.value("plain", as: .json) == .string("plain"))
        #expect(try CSVColumnInference.value("  ", as: .number) == .null)
        #expect(throws: CSVColumnInference.ConversionError(cell: "warm", type: .number)) {
            try CSVColumnInference.value("warm", as: .number)
        }
        #expect(throws: CSVColumnInference.ConversionError.self) { try CSVColumnInference.value("2", as: .boolean) }
        #expect(throws: CSVColumnInference.ConversionError.self) { try CSVColumnInference.value("soon", as: .datetime) }
    }

    @Test("convert: objects keyed by column name, empties left out, problems with row numbers")
    func convert() throws {
        let table = try CSVFormat.decode("room,temp\nattic,21\nhall,\ncellar,cold\n")
        var columns = CSVColumnInference.infer(header: table.header, rows: table.rows)
        #expect(columns.map(\.type) == [.text, .text])
        #expect(CSVColumnInference.convert(table, columns: columns).problemCount == 0)
        columns[1].type = .number
        let conversion = CSVColumnInference.convert(table, columns: columns)
        #expect(conversion.rows[0] == ["room": "attic", "temp": 21])
        #expect(conversion.rows[1] == ["room": "hall"])
        #expect(conversion.problemCount == 1)
        #expect(conversion.problems.first?.description == "Row 3: “cold” in temp is not a number.")
    }

    // MARK: Bulk insert

    @Test("createTable(rows:) creates the table and inserts every row; generated columns read the values")
    func bulkInsert() async throws {
        let database = try AppDatabase.inMemory()
        let tables = UserTables(database: database)
        let table = try CSVFormat.decode("room,temp,open\nattic,21.5,yes\nhall,,no\n")
        let columns = CSVColumnInference.infer(header: table.header, rows: table.rows)
        let rows = CSVColumnInference.convert(table, columns: columns).rows
        let count = try await tables.createTable("climate", columns: columns.map(\.declared), rows: rows)
        #expect(count == 2)
        let info = try #require(try await tables.listTables().first { $0.name == "climate" })
        #expect(info.rowCount == 2)
        #expect(info.declaredColumns.map(\.type) == [.text, .number, .boolean])
        let values = try await database.read { db in
            try Row.fetchAll(db, sql: "SELECT room, temp, open FROM user_climate ORDER BY id").map {
                [$0["room"] as String?, ($0["temp"] as Double?).map { "\($0)" }, ($0["open"] as Int?).map { "\($0)" }]
            }
        }
        #expect(values == [["attic", "21.5", "1"], ["hall", nil, "0"]])
        #expect(try await tables.insert(rows: [["room": "loft"]], into: "climate") == 1)
    }

    @Test("a bad row rolls the whole transaction back, the table included")
    func rollback() async throws {
        let database = try AppDatabase.inMemory()
        let tables = UserTables(database: database)
        await #expect(throws: BulkInsertError.rowIsNotAnObject(row: 2, type: "string")) {
            try await tables.createTable("t", columns: [], rows: [["a": 1], .string("x")])
        }
        #expect(try await tables.listTables().isEmpty)
        try await tables.createTable("t", columns: [])
        await #expect(throws: BulkInsertError.self) {
            try await tables.insert(rows: [["a": 1], ["a": 2], 3], into: "t")
        }
        #expect(try await tables.listTables().first?.rowCount == 0)
    }

    @Test("the row cap refuses more than 200,000 rows before writing")
    func cap() async throws {
        let tables = try UserTables(database: AppDatabase.inMemory())
        let rows = [JSONValue](repeating: ["a": 1], count: UserTables.bulkInsertRowLimit + 1)
        await #expect(throws: BulkInsertError.tooManyRows(count: 200_001, limit: 200_000)) {
            try await tables.createTable("big", columns: [], rows: rows)
        }
        #expect(try await tables.listTables().isEmpty)
        #expect(CSVFormat.maxDecodeBytes == 50 * 1024 * 1024)
    }
}
