// BuiltInRunViewsOverviewTests — the Data overview lists "Flow runs" and "Flows" beside Device events once the model
// has started (D-57 note 2026-11-15), and the autocomplete schema carries their own row counts.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Built-in run views in the overview")
@MainActor
struct BuiltInRunViewsOverviewTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("the overview shows Device events, Flow runs and Flows; their counts and the schema follow the store")
    func overview() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        try await DataPreview.seedDeviceLog(database, now: Self.anchor)
        try await BuiltInRunViewsTests.seedRuns(database)
        let defaults = try #require(UserDefaults(suiteName: "builtin-runs-overview-\(UUID().uuidString)"))
        let model = DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: defaults, now: { Self.anchor }
        )
        await model.start()
        #expect(model.builtInSummaries.map(\.name) == BuiltInTable.all)
        #expect(model.builtInSummaries.map(\.info.rowCount) == [40, 7, 2])
        #expect(model.overviewRows.contains { $0.title == "Flow runs" && $0.isBuiltIn })
        #expect(model.overviewRows.contains { $0.title == "Flows" && $0.isBuiltIn })
        model.overviewSearch = "runs"
        #expect(model.visibleBuiltInSummaries.map(\.name) == [BuiltInTable.flowRuns])
        await model.rebuildSchema()
        #expect(model.autocomplete.schema.first { $0.name == BuiltInTable.flowRuns }?.rowCount == 7)
        #expect(model.autocomplete.schema.first { $0.name == BuiltInTable.flows }?.rowCount == 2)
        await model.open(BuiltInTable.flowRuns)
        #expect(model.openSummary?.info.rowCount == 7)
        #expect(BuiltInTable.emptyText(of: BuiltInTable.flowRuns) == "No Flow has run yet.")
        #expect(BuiltInTable.emptyText(of: BuiltInTable.flows) == "No Flows yet.")
        model.stop()
    }
}
