// RetentionTests — per-table retention in the Data tab (D-68, ADR 0032 §3): load, set, built-in exclusion,
// invalid days, the display string and the sheet's choices.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Data retention")
@MainActor
struct RetentionTests {
    private func makeModel() async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let defaults = try #require(UserDefaults(suiteName: "retention-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        return model
    }

    @Test("a table keeps rows forever until a retention is set; set and clear round-trip")
    func roundTrip() async throws {
        let model = try await makeModel()
        #expect(model.retentionDays(for: "readings") == nil)
        #expect(await model.setRetention(table: "readings", days: 30))
        #expect(model.retentionDays(for: "readings") == 30)
        #expect(model.retentionByTable == ["readings": 30])
        #expect(await model.setRetention(table: "readings", days: nil))
        #expect(model.retentionDays(for: "readings") == nil)
    }

    @Test("built-in tables have no retention and are never written")
    func builtInExcluded() async throws {
        let model = try await makeModel()
        let name = try #require(BuiltInTable.all.first)
        #expect(await !(model.setRetention(table: name, days: 30)))
        #expect(model.retentionDays(for: name) == nil)
        #expect(model.retentionByTable.isEmpty)
    }

    @Test("invalid days and unknown tables surface an error and change nothing")
    func invalid() async throws {
        let model = try await makeModel()
        #expect(await !(model.setRetention(table: "readings", days: 0)))
        #expect(model.errorMessage != nil)
        #expect(model.retentionDays(for: "readings") == nil)
        model.errorMessage = nil
        #expect(await !(model.setRetention(table: "nope", days: 7)))
        #expect(model.errorMessage != nil)
    }

    @Test("the overview cell reads Forever or N days")
    func label() {
        #expect(DataModel.retentionLabel(nil) == "Forever")
        #expect(DataModel.retentionLabel(30) == "30 days")
        #expect(DataModel.retentionLabel(1) == "1 day")
    }

    @Test("the Retention column sorts forever as the longest: first descending, last ascending")
    func sorting() async throws {
        let model = try await makeModel()
        await model.setRetention(table: "readings", days: 7)
        model.overviewSort = RowSort(column: OverviewColumn.retention.rawValue, ascending: false)
        #expect(model.visibleSummaries.map(\.name) == ["door_events", "readings"])
        model.overviewSort = RowSort(column: OverviewColumn.retention.rawValue, ascending: true)
        #expect(model.visibleSummaries.map(\.name) == ["readings", "door_events"])
    }

    @Test("sheet choices map to days; custom needs a whole number of at least 1")
    func choices() {
        #expect(RetentionChoice.choice(for: nil) == .forever)
        #expect(RetentionChoice.choice(for: 90) == .d90)
        #expect(RetentionChoice.choice(for: 45) == .custom)
        #expect(RetentionChoice.d365.resolve(custom: "") == .success(365))
        #expect(RetentionChoice.forever.resolve(custom: "") == .success(nil))
        #expect(RetentionChoice.custom.resolve(custom: " 45 ") == .success(45))
        #expect(RetentionChoice.custom.resolve(custom: "0") == .failure(RetentionInputError()))
        #expect(RetentionChoice.custom.resolve(custom: "x") == .failure(RetentionInputError()))
    }
}
