// TimeRangeHostedTests — the toolbar with the time range picker and the panel editor with its Time range row (D-119),
// hosted offscreen (`SectionTableHost`): both draw, and a range picked through the model redraws the toolbar.

#if canImport(AppKit) && DEBUG
    import FlowEngine
    import FlowFormat
    import FlowStore
    @testable import FlowUI
    import Foundation
    import Testing

    /// Part of the serialized hosted suite (one global probe, one offscreen window at a time).
    extension SectionGridInvalidationTests {
        @Test("Dashboard toolbar: the picker draws beside Add panel and follows a picked range")
        func timeRangeToolbar() async {
            let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
            await model.load()
            let hosted = SectionTableHost(DashboardToolbar(model: model), size: CGSize(width: 900, height: 60))
            defer { hosted.close() }
            await hosted.settle()
            #expect(model.timeRange == .defaultRange)
            model.setTimeRange(.preset(.last90Days))
            await hosted.settle()
            #expect(model.timeRange == .preset(.last90Days))
            #expect(model.document?.dashboard.timeRange == .object(["preset": .string("90d")]))
        }

        @Test("Panel editor: the Time range row draws under the SQL field and inserts into the draft")
        func timeRangeEditorRow() async {
            let panel = Panel(
                title: "T", frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: .stat(StatOptions()),
                sql: "SELECT 1"
            )
            let model = PanelEditorModel(panel: panel, columns: 12) { _ in DashboardModel.emptyResult }
            let hosted = SectionTableHost(TimeRangeHelperRow(model: model), size: CGSize(width: 900, height: 120))
            defer { hosted.close() }
            await hosted.settle()
            model.insertTimeRange()
            await hosted.settle()
            #expect(model.sql == "SELECT 1 recorded_at BETWEEN :from AND :to")
            #expect(!model.canInsertTimeRange)
        }
    }
#endif
