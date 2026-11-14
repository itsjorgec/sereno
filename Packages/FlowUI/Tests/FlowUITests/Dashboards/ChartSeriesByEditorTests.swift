// ChartSeriesByEditorTests — the editor's Series by popup (D-120): None and the text columns, the option it writes
// for line and bar, the reset when a preview lacks the column; and ⌘D's model call selecting the copy.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@MainActor
@Suite("Series by in the editor, duplicate selection (D-120)")
struct ChartSeriesByEditorTests {
    private nonisolated static let rooms = PanelEditorModelTests.result([
        ("hour", .datetime), ("room", .text), ("floor", .text), ("humidity", .number),
    ])

    @Test("Series by lists the text columns and writes series_by for line and bar; None is nil")
    func seriesByOptions() async {
        let line = PanelEditorModelTests.model(PanelEditorModelTests.panel(.line)) { _ in Self.rooms }
        await line.runPreview()
        #expect(line.textColumns == ["room", "floor"])
        #expect(line.seriesBy == nil, "inference stays the default")
        line.seriesBy = PanelSeriesByChoice.column(for: "floor")
        #expect(line.panel.options == .line(LineOptions(x: "hour", series: ["humidity"], seriesBy: "floor")))
        line.seriesBy = PanelSeriesByChoice.column(for: PanelSeriesByChoice.none)
        #expect(line.seriesBy == nil)

        let bar = PanelEditorModelTests.model(PanelEditorModelTests.panel(.bar)) { _ in Self.rooms }
        await bar.runPreview()
        bar.seriesBy = "room"
        #expect(bar.panel.options == .bar(BarOptions(x: "hour", y: "humidity", seriesBy: "room")))

        let stat = PanelEditorModelTests.model()
        stat.seriesBy = "room"
        #expect(stat.seriesBy == nil)
    }

    @Test("a preview without the Series by column sets it back to None; one with it keeps it")
    func seriesByReset() async {
        let options = LineOptions(x: "hour", series: ["humidity"], seriesBy: "room")
        let keeps = PanelEditorModelTests.model(
            Panel(frame: PanelEditorModelTests.frame, options: .line(options), sql: "SELECT 1")
        ) { _ in Self.rooms }
        await keeps.runPreview()
        #expect(keeps.seriesBy == "room")
        let drops = PanelEditorModelTests.model(
            Panel(frame: PanelEditorModelTests.frame, options: .line(options), sql: "SELECT 1")
        ) { _ in PanelEditorModelTests.mixed }
        await drops.runPreview()
        #expect(drops.seriesBy == nil)
    }

    @Test("Duplicate (⌘D) selects the copy")
    func duplicateSelects() async throws {
        let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        await model.load()
        let document = try #require(model.document)
        let id = document.addNewPanel()
        document.selectedPanelID = nil
        let copy = try #require(model.duplicatePanel(id))
        #expect(copy != id)
        #expect(document.selectedPanelID == copy)
        #expect(document.dashboard.panels.count == 2)
    }
}
