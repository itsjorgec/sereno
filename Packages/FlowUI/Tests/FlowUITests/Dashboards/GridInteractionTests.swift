// GridInteractionTests — the dashboard grid's interaction state (D-64): the drag session's target and float-up
// preview (the same layout the document produces on drop), one commit per drop through the controller, the keyboard
// map, the delete confirmation, the VoiceOver wording, the resize cursor, and the host's selection binding.

import FlowEngine
@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("Dashboard grid interaction")
@MainActor
struct GridInteractionTests {
    private let geometry = GridGeometry(width: 12 * 50 + 11 * 12, columns: 12, rowHeight: 60, gutter: 12)

    private func panel(_ title: String, _ x: Int, _ y: Int, _ width: Int = 6, _ height: Int = 4) -> Panel {
        Panel(
            title: title,
            frame: GridFrame(x: x, y: y, width: width, height: height),
            options: .defaults(for: .stat),
            sql: "SELECT 1"
        )
    }

    private func frames(_ panels: [Panel]) -> [Panel.ID: GridFrame] {
        Dictionary(uniqueKeysWithValues: panels.map { ($0.id, $0.frame) })
    }

    // MARK: Drag session

    @Test("A drag session starts on a known panel only, with the current layout as its preview")
    func sessionStart() throws {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        let session = try #require(GridDragSession(id: panels[0].id, kind: .move, panels: panels))
        #expect(session.origin == panels[0].frame)
        #expect(session.preview == frames(panels))
        #expect(session.commit == nil)
        #expect(GridDragSession(id: UUID(), kind: .move, panels: panels) == nil)
    }

    @Test("A move preview is GridLayout.place on a copy, recomputed only when the target cell changes")
    func movePreview() throws {
        let panels = [panel("A", 0, 0), panel("B", 6, 0), panel("C", 0, 4, 12, 2)]
        let first = panels[0].id
        var session = try #require(GridDragSession(id: first, kind: .move, panels: panels))
        #expect(session.update(translation: CGSize(width: 20, height: 20), panels: panels, geometry: geometry) == false)
        #expect(session.preview == frames(panels))

        let changed = session.update(translation: CGSize(width: 6 * 62, height: 0), panels: panels, geometry: geometry)
        #expect(changed)
        let target = GridFrame(x: 6, y: 0, width: 6, height: 4)
        #expect(session.target == target)
        #expect(session.preview == frames(GridLayout.place(first, at: target, in: panels, columns: 12)))
        #expect(session.landing == session.preview[first])
        #expect(session.commit == .move(first, target))

        #expect(session.update(translation: CGSize(width: 6 * 62 + 10, height: 5), panels: panels, geometry: geometry)
            == false)
        #expect(session.translation == CGSize(width: 6 * 62 + 10, height: 5))
    }

    @Test("The ghost lands where float-up puts the panel, above the pointer's row when the space is free")
    func landingFloatsUp() throws {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        var session = try #require(GridDragSession(id: panels[1].id, kind: .move, panels: panels))
        session.update(translation: CGSize(width: 0, height: 10 * 72), panels: panels, geometry: geometry)
        #expect(session.target == GridFrame(x: 6, y: 10, width: 6, height: 4))
        #expect(session.landing == GridFrame(x: 6, y: 0, width: 6, height: 4))
    }

    @Test("A resize preview is GridLayout.resize on a copy, committed as width and height")
    func resizePreview() throws {
        let panels = [panel("A", 0, 0), panel("B", 6, 0), panel("C", 0, 4)]
        let first = panels[0].id
        var session = try #require(GridDragSession(id: first, kind: .resize, panels: panels))
        session.update(translation: CGSize(width: 2 * 62, height: 72), panels: panels, geometry: geometry)
        #expect(session.target == GridFrame(x: 0, y: 0, width: 8, height: 5))
        #expect(session.preview == frames(GridLayout.resize(first, width: 8, height: 5, in: panels, columns: 12)))
        #expect(session.commit == .resize(first, width: 8, height: 5))
        session.update(translation: .zero, panels: panels, geometry: geometry)
        #expect(session.commit == nil)
        #expect(session.preview == frames(panels))
    }

    @Test("The preview equals what the document produces for the drop")
    func previewMatchesDocument() throws {
        let panels = [panel("A", 0, 0), panel("B", 6, 0), panel("C", 0, 4, 4, 2), panel("D", 4, 4, 8, 3)]
        let document = DashboardDocument(dashboard: Dashboard(slug: "home", name: "Home", panels: panels), save: nil)
        var session = try #require(GridDragSession(id: panels[3].id, kind: .move, panels: panels))
        session.update(translation: CGSize(width: -4 * 62, height: -4 * 72), panels: panels, geometry: geometry)
        guard case let .move(id, frame) = try #require(session.commit) else {
            Issue.record("expected a move")
            return
        }
        document.movePanel(id, to: frame)
        #expect(frames(document.dashboard.panels) == session.preview)
    }

    // MARK: Controller

    @Test("The controller selects on the first event and commits once on the drop")
    func controllerCommitsOnce() {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        let controller = GridDragController()
        var began: [Panel.ID] = []
        var commits: [GridCommit] = []
        controller.sync(
            panels: panels,
            geometry: geometry,
            onBegin: { began.append($0) },
            onCommit: { commits.append($0) }
        )
        for step in 1 ... 6 {
            controller.drag(panels[0].id, kind: .move, translation: CGSize(width: CGFloat(step) * 62, height: 0))
        }
        #expect(began == [panels[0].id])
        #expect(controller.session?.target == GridFrame(x: 6, y: 0, width: 6, height: 4))
        #expect(commits.isEmpty)
        controller.end()
        #expect(controller.session == nil)
        #expect(commits == [.move(panels[0].id, GridFrame(x: 6, y: 0, width: 6, height: 4))])
    }

    @Test("A drop back on the origin, a cancel or an unknown panel commits nothing")
    func controllerNoCommit() {
        let panels = [panel("A", 0, 0)]
        let controller = GridDragController()
        var commits: [GridCommit] = []
        controller.sync(panels: panels, geometry: geometry, onBegin: { _ in }, onCommit: { commits.append($0) })
        controller.drag(panels[0].id, kind: .resize, translation: CGSize(width: 10, height: 10))
        controller.end()
        controller.drag(panels[0].id, kind: .move, translation: CGSize(width: 200, height: 0))
        controller.cancel()
        controller.end()
        controller.drag(UUID(), kind: .move, translation: CGSize(width: 200, height: 0))
        #expect(controller.session == nil)
        controller.end()
        #expect(commits.isEmpty)
    }

    // MARK: Keyboard

    /// Rewritten from "In Edit layout arrows nudge…", which also pinned arrows doing nothing outside the mode.
    @Test("Arrows nudge and ⇧-arrows grow the selection by one cell, with no layout mode (D-125)")
    func arrowKeys() {
        let cases: [(GridKey, delta: (Int, Int))] = [
            (.left, (-1, 0)),
            (.right, (1, 0)),
            (.up, (0, -1)),
            (.down, (0, 1)),
        ]
        for (key, (dx, dy)) in cases {
            #expect(GridKeyCommand.resolve(key, shift: false, hasSelection: true) == .nudge(dx: dx, dy: dy))
            #expect(GridKeyCommand.resolve(key, shift: true, hasSelection: true) == .grow(dw: dx, dh: dy))
        }
    }

    @Test("An arrow on the selected panel moves it in the document, one undo entry, nothing switched on")
    func arrowMovesDocument() throws {
        let only = panel("A", 0, 0)
        let document = DashboardDocument(dashboard: Dashboard(slug: "home", name: "Home", panels: [only]), save: nil)
        document.selectedPanelID = only.id
        let command = try #require(GridKeyCommand.resolve(.right, shift: false, hasSelection: true))
        guard case let .nudge(dx, dy) = command else {
            Issue.record("expected a nudge")
            return
        }
        document.nudge(dx: dx, dy: dy)
        #expect(document.dashboard.panel(only.id)?.frame.x == 1)
        let grow = try #require(GridKeyCommand.resolve(.down, shift: true, hasSelection: true))
        guard case let .grow(dw, dh) = grow else {
            Issue.record("expected a grow")
            return
        }
        document.grow(dw: dw, dh: dh)
        #expect(document.dashboard.panel(only.id)?.frame.height == 5)
        #expect(document.undoStack.undoCount == 2)
    }

    @Test("↩ opens, ⌫ asks to delete, ⎋ deselects; nothing without a selection")
    func otherKeys() {
        #expect(GridKeyCommand.resolve(.returnKey, shift: false, hasSelection: true) == .open)
        #expect(GridKeyCommand.resolve(.delete, shift: false, hasSelection: true) == .requestDelete)
        #expect(GridKeyCommand.resolve(.escape, shift: false, hasSelection: true) == .deselect)
        for key in [GridKey.left, .right, .up, .down, .returnKey, .delete, .escape] {
            #expect(GridKeyCommand.resolve(key, shift: false, hasSelection: false) == nil)
        }
    }

    // MARK: Handles (D-125)

    @Test("Handles are hidden at rest and show on hover and on the selected panel")
    func handleVisibility() {
        #expect(!GridHandleVisibility.isShown(isHovered: false, isSelected: false))
        #expect(GridHandleVisibility.isShown(isHovered: true, isSelected: false))
        #expect(GridHandleVisibility.isShown(isHovered: false, isSelected: true))
        #expect(GridHandleVisibility.isShown(isHovered: true, isSelected: true))
    }

    @Test("The hover follows the pointer; a late exit from the previous panel does not clear the new one")
    func hoverState() {
        let first = UUID()
        let second = UUID()
        let hover = GridHoverState()
        #expect(hover.panelID == nil)
        hover.set(first, hovering: true)
        #expect(hover.isHovered(first))
        hover.set(second, hovering: true)
        hover.set(first, hovering: false)
        #expect(hover.isHovered(second))
        #expect(!hover.isHovered(first))
        hover.set(second, hovering: false)
        #expect(hover.panelID == nil)
    }

    @Test("A drag from the grip moves the panel in the document, one undo entry, with no layout mode")
    func gripDragMovesDocument() {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        let document = DashboardDocument(dashboard: Dashboard(slug: "home", name: "Home", panels: panels), save: nil)
        let controller = GridDragController()
        controller.sync(
            panels: document.dashboard.panels,
            geometry: geometry,
            onBegin: { document.selectedPanelID = $0 },
            onCommit: { commit in
                if case let .move(id, frame) = commit {
                    document.movePanel(id, to: frame)
                }
            }
        )
        controller.drag(panels[0].id, kind: .move, translation: CGSize(width: 6 * 62, height: 0))
        controller.end()
        #expect(document.selectedPanelID == panels[0].id, "the drag selected the panel")
        #expect(document.dashboard.panel(panels[0].id)?.frame.x == 6)
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("A drag from the corner resizes the panel in the document, one undo entry, with no layout mode")
    func cornerDragResizesDocument() {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        let document = DashboardDocument(dashboard: Dashboard(slug: "home", name: "Home", panels: panels), save: nil)
        let controller = GridDragController()
        controller.sync(
            panels: document.dashboard.panels,
            geometry: geometry,
            onBegin: { document.selectedPanelID = $0 },
            onCommit: { commit in
                if case let .resize(id, width, height) = commit {
                    document.resizePanel(id, width: width, height: height)
                }
            }
        )
        controller.drag(panels[0].id, kind: .resize, translation: CGSize(width: -2 * 62, height: 2 * 72))
        controller.end()
        #expect(document.dashboard.panel(panels[0].id)?.frame == GridFrame(x: 0, y: 0, width: 4, height: 6))
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("The toolbar is Refresh, time range, Add panel: no Edit layout (D-125)")
    func toolbarItems() {
        #expect(DashboardToolbar.Item.allCases == [.refresh, .timeRange, .addPanel])
    }

    @Test("Key equivalents map to grid keys")
    func keyEquivalents() {
        typealias Grid = DashboardGridView<EmptyView>
        #expect(Grid.gridKey(.leftArrow) == .left)
        #expect(Grid.gridKey(.rightArrow) == .right)
        #expect(Grid.gridKey(.upArrow) == .up)
        #expect(Grid.gridKey(.downArrow) == .down)
        #expect(Grid.gridKey(.return) == .returnKey)
        #expect(Grid.gridKey(.delete) == .delete)
        #expect(Grid.gridKey(.deleteForward) == .delete)
        #expect(Grid.gridKey(.escape) == .escape)
        #expect(Grid.gridKey("a") == nil)
    }

    // MARK: Delete confirmation, accessibility, cursor

    @Test("The delete confirmation names the panel, “Untitled panel” when it has no title")
    func deleteConfirmation() throws {
        let titled = panel("Average humidity", 0, 0)
        let untitled = panel("", 6, 0)
        let panels = [titled, untitled]
        let first = try #require(GridDeleteConfirmation(titled.id, in: panels))
        #expect(first.id == titled.id)
        #expect(first.title == "Delete panel “Average humidity”?")
        #expect(GridDeleteConfirmation(untitled.id, in: panels)?.title == "Delete panel “Untitled panel”?")
        #expect(GridDeleteConfirmation(UUID(), in: panels) == nil)
    }

    @Test("VoiceOver reads “Title, columns x to y” and offers four move actions")
    func accessibility() {
        #expect(GridAccessibility.label(panel("Humidity", 2, 0, 4, 2)) == "Humidity, columns 3 to 6")
        #expect(GridAccessibility.label(panel("", 0, 0, 12, 2)) == "Untitled panel, columns 1 to 12")
        #expect(GridAccessibility.moveActions.map(\.name) == ["Move left", "Move right", "Move up", "Move down"])
        #expect(GridAccessibility.moveActions.map { [$0.dx, $0.dy] } == [[-1, 0], [1, 0], [0, -1], [0, 1]])
    }

    @Test("The resize corner shows the column cursor on hover and the dominant axis while dragging")
    func resizeCursor() {
        #expect(GridResizeCursor.cursor(translation: nil) == .columnResize)
        #expect(GridResizeCursor.cursor(translation: CGSize(width: 10, height: 5)) == .columnResize)
        #expect(GridResizeCursor.cursor(translation: CGSize(width: 3, height: -20)) == .rowResize)
    }

    // MARK: Host

    @Test("The host's selection reads and writes the document's selected panel")
    func hostSelection() {
        let panels = [panel("A", 0, 0), panel("B", 6, 0)]
        let document = DashboardDocument(dashboard: Dashboard(slug: "home", name: "Home", panels: panels), save: nil)
        let selection = DashboardGridHost.selection(document)
        #expect(selection.wrappedValue == nil)
        selection.wrappedValue = panels[1].id
        #expect(document.selectedPanelID == panels[1].id)
        document.nudge(dx: -1, dy: 0)
        #expect(document.dashboard.panel(panels[1].id)?.frame.x == 5)
        document.deletePanel(panels[1].id)
        #expect(selection.wrappedValue == nil)
    }
}
