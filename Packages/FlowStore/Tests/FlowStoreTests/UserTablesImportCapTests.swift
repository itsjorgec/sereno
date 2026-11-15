@testable import FlowStore
import Foundation
import Testing

/// Data › Import… is capped like "Add table from CSV": bytes, rows, and the same row limit at the write
/// (review 2026-11-15, finding 8).
@Suite("Import size and row caps")
struct UserTablesImportCapTests {
    @Test("a CSV one byte over the import cap is refused; at the cap it reads")
    func csvByteCap() throws {
        let cap = ImportPreview.maxFileBytes
        let head = "a\n"
        let atCap = head + String(repeating: "x", count: cap - head.utf8.count)
        #expect(atCap.utf8.count == cap)
        _ = try ImportPreview.csv(atCap)
        #expect(throws: CSVFormat.ParseError.tooLarge(bytes: cap + 1, limit: cap)) {
            try ImportPreview.csv(atCap + "x")
        }
    }

    @Test("a JSON file one byte over the import cap is refused")
    func jsonByteCap() {
        let cap = ImportPreview.maxFileBytes
        let text = "[" + String(repeating: " ", count: cap) + "]"
        #expect(throws: CSVFormat.ParseError.tooLarge(bytes: cap + 2, limit: cap)) {
            try ImportPreview.json(text)
        }
    }

    @Test("parse stops at the row cap")
    func parseRowCap() throws {
        #expect(try CSVFormat.parse("h\n1\n2\n", maxRows: 2).count == 3)
        #expect(throws: CSVFormat.ParseError.tooManyRows(limit: 2)) { try CSVFormat.parse("h\n1\n2\n3\n", maxRows: 2) }
    }

    @Test("a JSON array over the row limit is refused")
    func jsonRowCap() {
        let text = "[" + Array(repeating: "{}", count: UserTables.bulkInsertRowLimit + 1).joined(separator: ",") + "]"
        #expect(throws: CSVFormat.ParseError.tooManyRows(limit: UserTables.bulkInsertRowLimit)) {
            try ImportPreview.json(text)
        }
    }

    @Test("importRows refuses a preview over the row limit with the bulk-insert error, writing nothing")
    func importRowsRowLimit() async throws {
        let database = try AppDatabase.inMemory()
        let count = UserTables.bulkInsertRowLimit + 1
        let preview = ImportPreview(
            columns: [], sourceRows: Array(repeating: [:], count: count),
            createdAt: Array(repeating: nil, count: count), skippedColumns: []
        )
        await #expect(throws: BulkInsertError.tooManyRows(count: count, limit: UserTables.bulkInsertRowLimit)) {
            try await database.userTables.importRows(into: "big", preview: preview)
        }
        #expect(try await database.userTables.listTables().isEmpty)
    }
}
