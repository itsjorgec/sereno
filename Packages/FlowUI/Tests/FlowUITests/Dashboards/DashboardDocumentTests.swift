// DashboardDocumentTests — the dashboard editor (ADR 0031 §5, D-64): one undo entry per mutation, typing coalesced,
// grid math through `GridLayout`, and the 1 s autosave firing once after quiet.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard document")
@MainActor
struct DashboardDocumentTests {
    /// A settable clock for the coalescing window.
    final class Clock {
        var now = Date(timeIntervalSinceReferenceDate: 0)
    }

    private func makeDocument(
        _ dashboard: Dashboard = .makeHome(),
        store: InMemoryDashboardStore? = nil,
        autosaveDelay: Duration? = nil,
        clock: Clock = Clock()
    ) -> DashboardDocument {
        var save: (@Sendable (Dashboard) async throws -> Void)?
        if let store {
            save = { @Sendable dashboard in try await store.save(dashboard) }
        }
        return DashboardDocument(dashboard: dashboard, save: save, autosaveDelay: autosaveDelay, now: { clock.now })
    }

    private func frame(_ document: DashboardDocument, _ id: Panel.ID) -> GridFrame? {
        document.dashboard.panel(id)?.frame
    }

    @Test("Add panel puts an untitled stat panel at the first free 6×4 spot, selects it, and undoes in one step")
    func addNewPanel() throws {
        let document = makeDocument()
        let first = document.addNewPanel()
        let second = document.addNewPanel()
        #expect(frame(document, first) == GridFrame(x: 0, y: 0, width: 6, height: 4))
        #expect(frame(document, second) == GridFrame(x: 6, y: 0, width: 6, height: 4))
        let panel = try #require(document.dashboard.panel(first))
        #expect(panel.title == "Untitled panel")
        #expect(panel.visualization == .stat)
        #expect(panel.sql.isEmpty)
        #expect(document.selectedPanelID == second)
        #expect(document.undoStack.undoCount == 2)
        #expect(document.saveState == .dirty)

        document.undo()
        #expect(document.dashboard.panels.map(\.id) == [first])
        #expect(document.selectedPanelID == nil)
        document.redo()
        #expect(document.dashboard.panels.map(\.id) == [first, second])
    }

    @Test("a third default panel goes below the first row")
    func defaultFrameWraps() {
        let document = makeDocument()
        document.addNewPanel()
        document.addNewPanel()
        let third = document.addNewPanel()
        #expect(frame(document, third) == GridFrame(x: 0, y: 4, width: 6, height: 4))
    }

    @Test("addPanel moves panels its frame covers out of the way and ignores a known id")
    func addPanelResolvesCollisions() {
        let document = makeDocument()
        let existing = document.addNewPanel()
        let wide = Panel(frame: GridFrame(x: 0, y: 0, width: 12, height: 2), visualization: .table, sql: "SELECT 1")
        document.addPanel(wide)
        #expect(GridLayout.isValid(document.dashboard.panels, columns: 12))
        #expect(frame(document, wide.id)?.y == 0)
        #expect(frame(document, existing)?.y == 2)
        let count = document.undoStack.undoCount
        document.addPanel(wide)
        #expect(document.undoStack.undoCount == count)
        #expect(document.dashboard.panels.count == 2)
    }

    @Test("Add humidity panels appends the group below the existing panels as one undo entry")
    func addHumidityPanels() throws {
        let document = makeDocument()
        let existing = document.addNewPanel()
        let group = Dashboard.humidityPanels(source: .userTable)
        document.addPanels(group)
        #expect(document.dashboard.panels.count == 4)
        #expect(document.undoStack.undoCount == 2)
        let expected = try GridLayout.appending(group, to: [#require(document.dashboard.panel(existing))], columns: 12)
        #expect(document.dashboard.panels == expected)
        document.undo()
        #expect(document.dashboard.panels.map(\.id) == [existing])
        document.addPanels([])
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("updatePanel replaces the panel; typing with one token coalesces until the window or endCoalescing")
    func updateCoalesces() throws {
        let clock = Clock()
        let document = makeDocument(clock: clock)
        let id = document.addNewPanel()
        var panel = try #require(document.dashboard.panel(id))
        for title in ["H", "Hu", "Hum"] {
            panel.title = title
            document.updatePanel(panel, token: .panel(id, "title"))
            clock.now += 0.1
        }
        #expect(document.undoStack.undoCount == 2)
        #expect(document.dashboard.panel(id)?.title == "Hum")

        clock.now += 1
        panel.title = "Humidity"
        document.updatePanel(panel, token: .panel(id, "title"))
        #expect(document.undoStack.undoCount == 3)

        document.endCoalescing()
        panel.title = "Humidity!"
        document.updatePanel(panel, token: .panel(id, "title"))
        #expect(document.undoStack.undoCount == 4)

        document.undo()
        #expect(document.dashboard.panel(id)?.title == "Humidity")
        document.undo()
        #expect(document.dashboard.panel(id)?.title == "Hum")
        document.undo()
        #expect(document.dashboard.panel(id)?.title == "Untitled panel")
    }

    @Test("updatePanel with a new frame places it through GridLayout; an unknown panel is ignored")
    func updateFrame() throws {
        let document = makeDocument()
        let first = document.addNewPanel()
        let second = document.addNewPanel()
        var panel = try #require(document.dashboard.panel(second))
        panel.frame = GridFrame(x: 0, y: 0, width: 6, height: 4)
        let before = document.dashboard.panels
        document.updatePanel(panel)
        #expect(document.dashboard.panels == GridLayout.place(second, at: panel.frame, in: before.map {
            $0.id == second ? panel : $0
        }, columns: 12))
        #expect(frame(document, first)?.y == 4)
        let count = document.undoStack.undoCount
        document.updatePanel(Panel(frame: panel.frame, visualization: .bar, sql: ""))
        #expect(document.undoStack.undoCount == count)
    }

    @Test("deletePanel floats the rest up, clears the selection and undoes")
    func delete() {
        let document = makeDocument()
        let top = document.addPanel(at: GridFrame(x: 0, y: 0, width: 12, height: 2))
        let below = document.addPanel(at: GridFrame(x: 0, y: 2, width: 6, height: 4))
        document.selectedPanelID = top
        document.deletePanel(top)
        #expect(document.dashboard.panel(top) == nil)
        #expect(frame(document, below)?.y == 0)
        #expect(document.selectedPanelID == nil)
        document.undo()
        #expect(frame(document, top) == GridFrame(x: 0, y: 0, width: 12, height: 2))
        #expect(frame(document, below)?.y == 2)
        let count = document.undoStack.undoCount
        document.deletePanel(UUID())
        #expect(document.undoStack.undoCount == count)
    }

    @Test("a drop and a resize are one undo entry each and match GridLayout")
    func moveAndResize() {
        let document = makeDocument()
        let first = document.addNewPanel()
        let second = document.addNewPanel()
        let start = document.dashboard.panels
        document.movePanel(second, to: GridFrame(x: 0, y: 0, width: 6, height: 4))
        #expect(document.dashboard.panels == GridLayout.place(
            second, at: GridFrame(x: 0, y: 0, width: 6, height: 4), in: start, columns: 12
        ))
        let moved = document.dashboard.panels
        document.resizePanel(first, width: 12, height: 3)
        #expect(document.dashboard.panels == GridLayout.resize(first, width: 12, height: 3, in: moved, columns: 12))
        #expect(document.undoStack.undoCount == 4)
        document.undo()
        #expect(document.dashboard.panels == moved)
        document.undo()
        #expect(document.dashboard.panels == start)
    }

    @Test("arrows and ⇧-arrows move and resize the selection one cell through GridLayout, one entry per press")
    func keyboard() {
        let document = makeDocument()
        let id = document.addNewPanel()
        let base = document.undoStack.undoCount

        var expected = GridLayout.move(id, dx: 1, dy: 0, in: document.dashboard.panels, columns: 12)
        document.nudge(dx: 1, dy: 0)
        #expect(document.dashboard.panels == expected)
        #expect(frame(document, id)?.x == 1)

        expected = GridLayout.resize(id, dw: 1, dh: 1, in: document.dashboard.panels, columns: 12)
        document.grow(dw: 1, dh: 1)
        #expect(document.dashboard.panels == expected)
        #expect(frame(document, id) == GridFrame(x: 1, y: 0, width: 7, height: 5))

        document.grow(dw: -10, dh: -10)
        #expect(frame(document, id)?.width == GridLayout.minimumWidth)
        #expect(frame(document, id)?.height == GridLayout.minimumHeight)
        #expect(document.undoStack.undoCount == base + 3)

        document.nudge(dx: -5, dy: 0)
        #expect(frame(document, id)?.x == 0)
        let count = document.undoStack.undoCount
        document.nudge(dx: -1, dy: 0)
        #expect(document.undoStack.undoCount == count, "a step that changes nothing records nothing")

        document.selectedPanelID = nil
        document.nudge(dx: 1, dy: 0)
        document.grow(dw: 1, dh: 0)
        #expect(document.undoStack.undoCount == count)
    }

    /// Rewritten from "Edit layout toggles and leaving it ends coalescing" (D-125 removed the mode): layout edits
    /// need nothing switched on, and the explicit `endCoalescing()` still splits typing into two entries.
    @Test("No layout mode: a drop, a resize and an arrow step each commit at once; endCoalescing splits typing")
    func layoutWithoutMode() throws {
        let clock = Clock()
        let document = makeDocument(clock: clock)
        let id = document.addNewPanel()
        document.movePanel(id, to: GridFrame(x: 6, y: 0, width: 6, height: 4))
        #expect(frame(document, id)?.x == 6)
        document.resizePanel(id, width: 4, height: 3)
        #expect(frame(document, id) == GridFrame(x: 6, y: 0, width: 4, height: 3))
        document.selectedPanelID = id
        document.nudge(dx: -1, dy: 0)
        #expect(frame(document, id)?.x == 5)
        #expect(document.undoStack.undoCount == 4)

        var panel = try #require(document.dashboard.panel(id))
        panel.title = "A"
        document.updatePanel(panel, token: .panel(id, "title"))
        document.endCoalescing()
        panel.title = "AB"
        document.updatePanel(panel, token: .panel(id, "title"))
        #expect(document.undoStack.undoCount == 6)
    }

    @Test("autosave fires once, after the delay, for a burst of edits")
    func autosaveOnce() async throws {
        let store = InMemoryDashboardStore()
        let document = makeDocument(store: store, autosaveDelay: .milliseconds(150))
        document.addNewPanel()
        document.addNewPanel()
        document.nudge(dx: 0, dy: 1)
        #expect(document.saveState == .dirty)
        #expect(await store.saves.isEmpty)
        try await UITest.waitUntil("autosave") { document.saveState == .saved }
        try await Task.sleep(for: .milliseconds(250))
        let saves = await store.saves
        #expect(saves.count == 1)
        #expect(saves.last == document.dashboard)
        #expect(document.saveCount == 1)
    }

    @Test("without autosave nothing saves until save(); flush saves only when dirty; a failure is reported")
    func manualSave() async {
        let store = InMemoryDashboardStore()
        let document = makeDocument(store: store, autosaveDelay: nil)
        await document.flush()
        #expect(await store.saves.isEmpty)
        document.addNewPanel()
        await document.flush()
        #expect(await store.saves.count == 1)
        #expect(document.saveState == .saved)
        await store.fail(with: "disk full")
        document.addNewPanel()
        await document.save()
        #expect(document.saveState == .failed("disk full"))
    }
}

private extension DashboardDocument {
    /// Adds a 2-column-or-wider panel at `frame` and returns its id.
    func addPanel(at frame: GridFrame) -> Panel.ID {
        let panel = Panel(frame: frame, visualization: .stat, sql: "")
        addPanel(panel)
        return panel.id
    }
}
