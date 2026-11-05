// CSVImportModelTests — Add table from CSV (D-74): the sheet model fills name, columns, preview and counts from a
// file, an overridden type that cells do not fit blocks Create with row numbers, and Create makes the table with
// every row and opens it. In-memory database only.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Add table from CSV")
@MainActor
struct CSVImportModelTests {
    static let fixture = """
    Room,Humidity (%),Window open,Logged at,Note
    attic,41.5,yes,2026-11-01T08:00:00Z,dry
    hall,,no,2026-11-01T09:00:00Z,
    cellar,63,no,2026-11-01T10:00:00Z,"damp, cold"

    """

    private func makeDataModel() async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        let model = try DataModel(runtime: nil, tables: database.userTables, defaults: UITest.defaults())
        await model.start()
        return model
    }

    @Test("loading a CSV fills the suggested name, inferred columns, preview and counts")
    func fill() async {
        let csv = CSVImportModel()
        csv.load(text: Self.fixture, fileName: "Humidity Log.csv")
        #expect(csv.isLoading)
        await csv.settle()
        #expect(csv.phase == .loaded)
        #expect(csv.suggestedTableName == "humidity_log")
        #expect(csv.columns.map(\.name) == ["room", "humidity", "window_open", "logged_at", "note"])
        #expect(csv.columns.map(\.type) == [.text, .number, .boolean, .datetime, .text])
        #expect(csv.columns[1].nullable && !csv.columns[0].nullable)
        #expect(csv.summary == "3 rows · 5 columns")
        #expect(csv.previewRows.count == 3)
        #expect(csv.previewRows[2][4] == "damp, cold")
        #expect(csv.problemCount == 0 && csv.canCreate)
    }

    @Test("the preview stops at 20 rows")
    func previewLimit() async {
        let csv = CSVImportModel()
        csv.load(text: "n\n" + (1 ... 30).map(String.init).joined(separator: "\n"), fileName: "n.csv")
        await csv.settle()
        #expect(csv.rowCount == 30)
        #expect(csv.previewRows.count == CSVImportModel.previewLimit)
    }

    @Test("a ragged row fails the load with its row number; reset returns to the manual sheet")
    func ragged() async {
        let csv = CSVImportModel()
        csv.load(text: "a,b\n1,2\n3\n", fileName: "bad.csv")
        await csv.settle()
        #expect(csv.phase == .failed("Row 2 (line 3) has 1 field; the header has 2."))
        #expect(!csv.canCreate)
        csv.reset()
        #expect(csv.phase == .idle && csv.fileName == nil)
    }

    @Test("overriding a type that cells do not fit lists the rows and blocks Create; reverting clears it")
    func overrideBlocks() async {
        let csv = CSVImportModel()
        csv.load(text: Self.fixture, fileName: "humidity.csv")
        await csv.settle()
        let room = csv.columns[0].id
        csv.setType(.number, for: room)
        await csv.settle()
        #expect(csv.problemCount == 3)
        #expect(csv.problems.first?.description == "Row 1: “attic” in room is not a number.")
        #expect(!csv.canCreate)
        csv.setType(.text, for: room)
        await csv.settle()
        #expect(csv.problemCount == 0 && csv.canCreate)
        csv.columns[0].name = "id"
        #expect(csv.nameProblem(of: csv.columns[0]) != nil && !csv.canCreate, "reserved names block Create")
    }

    @Test("create makes the table with every row, the chosen types, and opens it")
    func create() async throws {
        let model = try await makeDataModel()
        let csv = CSVImportModel()
        csv.load(text: Self.fixture, fileName: "Humidity Log.csv")
        await csv.settle()
        csv.setType(.text, for: csv.columns[1].id)
        await csv.settle()
        let count = try await csv.create(named: "humidity_log", in: model)
        #expect(count == 3)
        #expect(model.openTable == "humidity_log")
        let summary = try #require(model.summaries.first { $0.name == "humidity_log" })
        #expect(summary.info.rowCount == 3)
        #expect(summary.info.declaredColumns.map(\.type) == [.text, .text, .boolean, .datetime, .text])
        #expect(model.page?.rows.count == 3)
        await #expect(throws: (any Error).self, "a second table of the same name is refused") {
            try await csv.create(named: "humidity_log", in: model)
        }
    }
}
