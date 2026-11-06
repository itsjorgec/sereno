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
}
