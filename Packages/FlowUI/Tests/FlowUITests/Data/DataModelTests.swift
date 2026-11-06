// DataModelTests — the Data tab model against an in-memory store: overview, paging, filters, selection, ⌘C CSV,
// promote, delete, rename, import, export and query history (DESIGN §10, D-33).

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data model")
@MainActor
struct DataModelTests {
    private func makeModel() async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let defaults = try #require(UserDefaults(suiteName: "data-model-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        return model
    }

    @Test("start loads the overview; search and sort apply to it")
    func overview() async throws {
        let model = try await makeModel()
        #expect(model.isAvailable)
        #expect(model.visibleSummaries.map(\.name) == ["door_events", "readings"])
        model.overviewSort = RowSort(column: OverviewColumn.rows.rawValue, ascending: false)
        #expect(model.visibleSummaries.map(\.name) == ["readings", "door_events"], "most rows first, descending")
        model.overviewSearch = "door"
        #expect(model.visibleSummaries.map(\.name) == ["door_events"])
        model.overviewSearch = "log_climate"
        model.updateWriters(flows: DataPreview.flows)
        #expect(model.visibleSummaries.map(\.name) == ["readings"], "search matches writers too")
        #expect(model.autocomplete.schema.count == 2)
    }

    @Test("opening a table loads the first page in the default column order")
    func openTable() async throws {
        let model = try await makeModel()
        await model.open("readings")
        #expect(model.page?.rows.count == 25)
        #expect(model.page?.matchingCount == 48)
        #expect(model.content.columns.map(\.name) == [
            "id", "created_at", "room", "temperature_c", "motion", "updated_at", "data",
        ])
        await model.setPage(1)
        #expect(model.page?.rows.first?.id == 26)
        await model.setPageSize(50)
        #expect(model.page?.rows.count == 48)
        #expect(model.grid.pageIndex == 0)
    }

    @Test("filters and sort narrow and order the rows")
    func filterAndSort() async throws {
        let model = try await makeModel()
        await model.open("readings")
        await model.applyFilter(RowFilter(column: "room", op: .equals, value: "attic"))
        #expect(model.page?.matchingCount == 12)
        await model.toggleSort("temperature_c", additive: false)
        await model.toggleSort("temperature_c", additive: false)
        let temps = model.content.values.compactMap { $0[3].doubleValue }
        #expect(temps == temps.sorted(by: >))
        await model.setSearch("sensor-5")
        #expect(model.page?.rows.allSatisfy { row in row.values.contains { $0["sensor"] == "sensor-5" } } == true)
    }

    @Test("selection: click, ⌘-click toggles, ⇧-click extends; ⌘C copies CSV with a header")
    func selectionAndCopy() async throws {
        let model = try await makeModel()
        await model.open("door_events")
        model.select(2)
        model.select(4, extend: true)
        #expect(model.selection == [2, 3, 4])
        model.select(3, toggle: true)
        #expect(model.selection == [2, 4])
        let csv = try #require(model.selectionCSV())
        let rows = try CSVFormat.parse(csv)
        #expect(rows.count == 3)
        #expect(rows[0].first == "id")
        #expect(rows[1].first == "2")
        model.select(5)
        #expect(model.selection == [5])
    }

    @Test("promote to column adds a filterable column; delete rows removes the selection")
    func promoteAndDelete() async throws {
        let model = try await makeModel()
        await model.open("door_events")
        #expect(model.promotableKeys == ["state"])
        try await model.promote("state", type: .text)
        #expect(model.columns.contains { $0.name == "state" && $0.isGenerated })
        await model.applyFilter(RowFilter(column: "state", op: .equals, value: "open"))
        #expect(model.page?.matchingCount == 4)
        model.selection = Set(model.page?.rows.map(\.id) ?? [])
        await model.deleteSelectedRows()
        #expect(model.page?.matchingCount == 0)
        #expect(model.summaries.first { $0.name == "door_events" }?.info.rowCount == 8)
    }

    @Test("rename follows the open table; drop returns to the overview")
    func renameAndDrop() async throws {
        let model = try await makeModel()
        await model.open("door_events")
        try await model.renameTable("door_events", to: "doors")
        #expect(model.openTable == "doors")
        #expect(model.summaries.map(\.name) == ["doors", "readings"])
        try await model.dropTable("doors")
        #expect(model.openTable == nil)
        #expect(model.summaries.map(\.name) == ["readings"])
    }

    @Test("import: preview names the table from the file, appends to an existing one")
    func importFlow() async throws {
        let model = try await makeModel()
        try model.prepareImport(data: Data("door,state\nback,open\n".utf8), filename: "Door Events.csv")
        #expect(model.importTableName == "door_events")
        #expect(model.importAppends)
        let result = try #require(try await model.commitImport())
        #expect(result == ImportResult(createdTable: false, insertedRows: 1))
        #expect(model.summaries.first { $0.name == "door_events" }?.info.rowCount == 13)
        try model.prepareImport(data: Data(#"[{"x": 1}]"#.utf8), filename: "new.txt")
        #expect(model.importPreview?.columns.first?.type == .number, "JSON detected by content")
    }

    @Test("export of filtered rows uses the grid query and says so in the file name")
    func export() async throws {
        let model = try await makeModel()
        await model.open("readings")
        await model.applyFilter(RowFilter(column: "motion", op: .isTrue))
        let (data, name) = try await model.export(table: "readings", format: .csv, filtered: true)
        #expect(name.hasPrefix("readings-") && name.hasSuffix("-filtered.csv"))
        let rows = try CSVFormat.parse(String(bytes: data, encoding: .utf8) ?? "")
        #expect(rows.count == 17)
        let (all, allName) = try await model.export(table: "readings", format: .json, filtered: false)
        #expect(allName.hasSuffix(".json") && !allName.contains("filtered"))
        #expect(try ImportPreview.json(String(bytes: all, encoding: .utf8) ?? "").sourceRows.count == 48)
    }

    @Test("query mode runs, reports errors inline and keeps the last ten distinct queries")
    func queryMode() async throws {
        let model = try await makeModel()
        await model.open("readings")
        model.setQueryMode(true)
        #expect(model.queryText == "SELECT * FROM user_readings LIMIT 100")
        await model.runQuery()
        #expect(model.queryResult?.rows.count == 48)
        #expect(model.content.rowIDs.allSatisfy { $0 == nil })
        model.queryText = "SELECT * FROM flows"
        await model.runQuery()
        #expect(model.queryError?.kind == .forbiddenTable("flows"))
        for index in 0 ..< 12 {
            model.remember("SELECT \(index)")
        }
        model.remember("SELECT 5")
        #expect(model.history.count == DataModel.historyLimit)
        #expect(model.history.first == "SELECT 5")
        #expect(model.history.filter { $0 == "SELECT 5" }.count == 1)
    }
}
