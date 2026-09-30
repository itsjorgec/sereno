// EditorDocumentUndoTests — undo/redo, coalescing, the UndoManager bridge and validation (DESIGN §5, ADR 0027 §2).

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Editor document — undo and validation")
@MainActor
struct EditorDocumentUndoTests {
    @Test("an edit is undone and redone")
    func undoRedo() throws {
        let document = try UITest.document()
        document.setEnabled(false, for: ["lamp"])
        #expect(document.flow.action("lamp")?.enabled == false)
        document.undo()
        #expect(document.flow.action("lamp")?.enabled == true)
        #expect(document.canRedo)
        document.redo()
        #expect(document.flow.action("lamp")?.enabled == false)
    }

    @Test("typing the Flow name within 500 ms is one undo entry; a longer pause starts another")
    func typingCoalesces() throws {
        let clock = UITest.Clock()
        let document = try UITest.document(clock: clock)
        for name in ["E", "Ev", "Eve"] {
            document.setFlowName(name)
            clock.advance(0.3)
        }
        clock.advance(0.6)
        document.setFlowName("Eve!")
        #expect(document.undoStack.undoCount == 2)
        document.undo()
        #expect(document.flow.name == "Eve")
        document.undo()
        #expect(document.flow.name == "Evening")
    }

    @Test("a drag is one undo entry however long it pauses; the final position ends it")
    func dragCoalesces() throws {
        let clock = UITest.Clock()
        let document = try UITest.document(clock: clock)
        document.moveActions(["lamp": Point(x: 10, y: 150)], coalescing: true)
        clock.advance(5)
        document.moveActions(["lamp": Point(x: 20, y: 160)], coalescing: true)
        document.moveActions(["lamp": Point(x: 24, y: 160)], coalescing: false)
        document.moveActions(["lamp": Point(x: 32, y: 160)], coalescing: false)
        #expect(document.undoStack.undoCount == 2)
        document.undo()
        document.undo()
        #expect(document.flow.action("lamp")?.position == Point(x: 0, y: 140))
    }

    @Test("a no-op edit records nothing")
    func noOp() throws {
        let document = try UITest.document()
        document.setEnabled(true, for: ["lamp"])
        document.moveActions(["lamp": Point(x: 0, y: 140)], coalescing: false)
        #expect(!document.canUndo)
        #expect(document.saveState == .saved)
    }

    @Test("the UndoManager drives the same stack (Edit menu ⌘Z / ⇧⌘Z)")
    func undoManagerBridge() throws {
        let document = try UITest.document()
        let manager = UndoManager()
        manager.groupsByEvent = false
        document.attach(undoManager: manager)
        document.deleteActions(["lamp"], reconnecting: true)
        document.setFlowName("Night")
        #expect(manager.canUndo)
        manager.undo()
        #expect(document.flow.name == "Evening")
        manager.undo()
        #expect(document.flow.action("lamp") != nil)
        #expect(manager.canRedo)
        manager.redo()
        #expect(document.flow.action("lamp") == nil)
        document.undo() // routed through the manager
        #expect(document.flow.action("lamp") != nil)
        #expect(!manager.canUndo)
        document.detachUndoManager()
        #expect(!manager.canRedo)
    }

    @Test("undo keeps the enabled toggle and the stored version")
    func undoKeepsMetadata() throws {
        let document = try UITest.document()
        document.setFlowName("Night")
        var saved = document.flow
        saved.enabled = false
        saved.version = 7
        document.adoptSaved(saved)
        document.undo()
        #expect(document.flow.name == "Evening")
        #expect(document.flow.enabled == false)
        #expect(document.flow.version == 7)
    }

    @Test("issues are recomputed after every edit, and the validator hook replaces the check")
    func validation() throws {
        let document = try UITest.document()
        #expect(!document.issues.contains { $0.code == .noTrigger })
        document.deleteActions(["start"], reconnecting: false)
        #expect(document.issues.contains { $0.code == .noTrigger })
        document.validator = { _ in [] }
        #expect(document.issues.isEmpty)
        document.undo()
        #expect(document.issues.isEmpty)
    }

    @Test("selection keeps only existing slugs and follows deletions")
    func selection() throws {
        let document = try UITest.document()
        document.setSelection(["lamp", "ghost"])
        #expect(document.selection == ["lamp"])
        document.deleteActions(["lamp"], reconnecting: true)
        #expect(document.selection.isEmpty)
        document.selectAll()
        #expect(document.selection == ["start", "notify"])
    }

    @Test("the viewport persists per Flow and comes back when the Flow reopens")
    func viewportPersists() throws {
        let defaults = try UITest.defaults()
        let flow = UITest.chain()
        let document = try UITest.document(flow, defaults: defaults)
        let viewport = CanvasViewport(scale: 0.5, offset: CGPoint(x: 12, y: -40))
        document.viewportChanged(viewport)
        let reopened = try UITest.document(flow, defaults: defaults)
        #expect(reopened.viewport == viewport)
        let other = try UITest.document(Flow(slug: "other", name: "Other"), defaults: defaults)
        #expect(other.viewport == .identity)
    }

    @Test("zoom commands: fit caps at 100%, ⌘+ is 1.2×, 100% resets, requests are unique")
    func zoom() throws {
        let bounds = CGRect(x: 0, y: 0, width: 280, height: 56)
        let view = CGSize(width: 1000, height: 800)
        let fitted = ZoomCommand.fit.apply(to: .identity, contentBounds: bounds, viewSize: view)
        #expect(fitted.scale == 1)
        let zoomed = ZoomCommand.zoomIn.apply(to: .identity, contentBounds: bounds, viewSize: view)
        #expect(abs(zoomed.scale - 1.2) < 0.0001)
        #expect(ZoomCommand.actualSize.apply(to: zoomed, contentBounds: bounds, viewSize: view).scale == 1)
        #expect(ZoomCommand.scale(0.5).apply(to: zoomed, contentBounds: bounds, viewSize: view).scale == 0.5)
        let document = try UITest.document()
        document.requestZoom(.fit)
        let first = document.zoomRequest
        document.requestZoom(.fit)
        #expect(document.zoomRequest != first)
    }
}
