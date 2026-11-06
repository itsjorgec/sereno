// DataReloadTests — the Data model kept for the window's life (D-101): a late page read never lands under another
// table, a return to the section reloads the open table and the table list, query mode comes back as it was left
// without a stale result, and leaving the section takes its sheets with it. In-memory store, a gated page reader
// where the order matters; every wait is bounded.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data model across visits (D-101)", .timeLimit(.minutes(1)))
@MainActor
struct DataReloadTests {
    private func makeModel() async throws -> (DataModel, UserTables) {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let model = try DataModel(runtime: nil, tables: database.userTables, defaults: UITest.defaults())
        await model.start()
        return (model, database.userTables)
    }

    @Test("a page read that answers late is dropped: the grid shows the table asked for last")
    func lateReadIsDropped() async throws {
        let (model, tables) = try await makeModel()
        let gate = TestGate()
        model.pageLoader = { table, query, page in
            if table == "readings" {
                await gate.wait()
            }
            return try await tables.rows(in: table, query: query, page: page, now: Date())
        }
        let first = Task { await model.reset(to: "readings", filters: []) }
        try await UITest.waitUntil("the readings read to be held") { gate.count == 1 }
        await model.reset(to: "door_events", filters: [])
        #expect(model.page?.matchingCount == 12)
        gate.open()
        await first.value
        #expect(model.openTable == "door_events")
        #expect(model.page?.matchingCount == 12, "the readings page (48 rows) must not land under door_events")
        #expect(model.columns.contains { $0.name == "door" })
        #expect(!model.columns.contains { $0.name == "temperature_c" })
    }

    @Test("back in Data, a user table shows the rows written while the section was hidden, filters and sort kept")
    func returnReloadsTheOpenTable() async throws {
        let (model, tables) = try await makeModel()
        await model.open("door_events")
        await model.applyFilter(RowFilter(column: "door", op: .equals, value: "front"))
        await model.toggleSort("id", additive: false)
        model.select(1)
        #expect(model.page?.matchingCount == 6)
        model.stop()
        // A Flow's Store action writes while Data is hidden (no event reaches a stopped model).
        try await tables.insert(["door": .string("front"), "state": .string("open")], into: "door_events")
        await model.start()
        #expect(model.page?.matchingCount == 7, "the open page is read again")
        #expect(model.summaries.first { $0.name == "door_events" }?.info.rowCount == 13)
        #expect(model.grid.filters.map(\.value) == ["front"])
        #expect(model.grid.sort.map(\.column) == ["id"])
        #expect(model.selection == [1], "a selected row that still exists stays selected")
    }

    @Test("Back to a table left in query mode: the editor with its text, no stale result; leaving it shows the rows")
    func queryModeRestore() async throws {
        let (model, _) = try await makeModel()
        await model.open("readings")
        model.setQueryMode(true)
        model.queryText = "SELECT room FROM user_readings"
        await model.runQuery()
        #expect(model.queryResult?.rows.count == 48)
        let left = model.place
        // The "Data" crumb, another table queried, then Back to readings.
        _ = model.restore(.dataOverview)
        await model.open("door_events")
        model.setQueryMode(true)
        model.queryText = "SELECT door FROM user_door_events"
        await model.runQuery()
        #expect(model.restore(left), "the table's rows are read again")
        await model.reloadPage()
        #expect(model.openTable == "readings")
        #expect(model.isQueryMode)
        #expect(model.queryText == "SELECT room FROM user_readings", "the text it was left with")
        #expect(model.queryResult == nil, "SQL is never run again on Back, and no other table's result shows")
        #expect(model.content == .empty)
        model.setQueryMode(false)
        await model.pendingPageReload?.value
        #expect(model.page?.matchingCount == 48, "leaving query mode shows the table's rows")
        #expect(!model.content.rowIDs.isEmpty)
    }

    @Test("a query result never shows under another table")
    func resultStaysWithItsTable() async throws {
        let (model, _) = try await makeModel()
        await model.open("readings")
        model.setQueryMode(true)
        await model.runQuery()
        #expect(model.queryResult != nil)
        await model.open("door_events")
        model.setQueryMode(true)
        #expect(model.queryResult == nil)
        #expect(model.content == .empty)
    }

    @Test("leaving query mode reads the page again (rows written meanwhile show)")
    func leavingQueryModeReloads() async throws {
        let (model, tables) = try await makeModel()
        await model.open("door_events")
        model.setQueryMode(true)
        try await tables.insert(["door": .string("back")], into: "door_events")
        model.setQueryMode(false)
        await model.pendingPageReload?.value
        #expect(model.page?.matchingCount == 13)
    }

    @Test("⌘[ from a focused Data field: the grid's keys work again on return")
    func editingFlagResets() async throws {
        let (model, _) = try await makeModel()
        await model.open("readings")
        model.isEditingText = true // the search field or the SQL editor has focus
        model.stop() // ⌘[ leaves the section; the field goes away without reporting its focus loss
        #expect(!model.isEditingText)
        await model.start()
        model.isEditingText = true
        _ = model.restore(.dataOverview) // Back within Data: the table's fields go away
        #expect(!model.isEditingText)
        await model.open("readings")
        model.isEditingText = true
        let other = NavigationPlace.dataTable(DataPlace(table: "door_events", filters: [], isQueryMode: false))
        _ = model.restore(other)
        #expect(model.isEditingText, "table to table keeps the toolbar and its focused field on screen")
    }

    @Test("a table deleted while Data was hidden returns Data to the overview")
    func droppedWhileHidden() async throws {
        let (model, tables) = try await makeModel()
        await model.open("door_events")
        model.stop()
        try await tables.dropTable("door_events")
        await model.start()
        #expect(model.openTable == nil)
        #expect(model.page == nil)
        #expect(!model.hasTable("door_events"))
    }
}
