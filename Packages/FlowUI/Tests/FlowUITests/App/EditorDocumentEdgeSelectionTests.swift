// EditorDocumentEdgeSelectionTests — edge selection on the document (task 6.14e): one selection at a time,
// ⌫ deletes exactly the selected edge as one undoable edit, the selection clears when the edge disappears, and
// Edit › Delete enablement.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Editor document — edge selection")
@MainActor
struct EditorDocumentEdgeSelectionTests {
    private let lampToNotify = Edge(from: "lamp", to: "notify")
    private let startToLamp = Edge(from: "start", to: "lamp")

    @Test("selecting an edge clears the node selection")
    func edgeClearsNodes() throws {
        let document = try UITest.document()
        document.setSelection(["lamp", "notify"])
        document.setSelectedEdge(lampToNotify)
        #expect(document.selectedEdge == lampToNotify)
        #expect(document.selection.isEmpty)
    }

    @Test("selecting nodes clears the edge selection; so does deselecting")
    func nodesClearEdge() throws {
        let document = try UITest.document()
        document.setSelectedEdge(lampToNotify)
        document.setSelection(["start"])
        #expect(document.selectedEdge == nil)
        #expect(document.selection == ["start"])

        document.setSelectedEdge(startToLamp)
        document.setSelection([])
        #expect(document.selectedEdge == nil)
    }

    @Test("an edge the Flow lacks is not selected; nil deselects")
    func unknownEdgeIgnored() throws {
        let document = try UITest.document()
        document.setSelection(["lamp"])
        document.setSelectedEdge(Edge(from: "start", to: "notify"))
        #expect(document.selectedEdge == nil)
        #expect(document.selection == ["lamp"])

        document.setSelectedEdge(lampToNotify)
        document.setSelectedEdge(nil)
        #expect(document.selectedEdge == nil)
        #expect(document.selection.isEmpty)
    }

    @Test("⌫ with an edge selected removes exactly that edge, as one undo entry, and undo restores it")
    func deleteSelectedEdge() throws {
        let document = try UITest.document()
        let actions = document.flow.actions
        document.setSelectedEdge(lampToNotify)
        document.deleteSelection(reconnecting: true)
        #expect(document.flow.edgeSet() == [startToLamp])
        #expect(document.flow.actions == actions)
        #expect(document.undoStack.undoCount == 1)
        #expect(document.selectedEdge == nil)

        document.undo()
        #expect(document.flow.edgeSet() == [startToLamp, lampToNotify])
        #expect(document.flow.actions == actions)
    }

    @Test("⇧⌫ with an edge selected also removes only the edge (no reconnect semantics)")
    func deleteGapSelectedEdge() throws {
        let document = try UITest.document()
        document.setSelectedEdge(startToLamp)
        document.deleteSelection(reconnecting: false)
        #expect(document.flow.edgeSet() == [lampToNotify])
        #expect(document.flow.actions.count == 3)
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("⌫ with nodes selected still deletes and reconnects through (D-04)")
    func deleteNodesUnchanged() throws {
        let document = try UITest.document()
        document.setSelection(["lamp"])
        document.deleteSelection(reconnecting: true)
        #expect(document.flow.action("lamp") == nil)
        #expect(document.flow.edgeSet() == [Edge(from: "start", to: "notify")])
    }

    @Test("the edge selection clears when an edit removes the edge")
    func clearsWhenEdgeDisappears() throws {
        let document = try UITest.document()
        document.setSelectedEdge(lampToNotify)
        document.disconnectAllInputs(of: "notify")
        #expect(document.selectedEdge == nil)

        document.setSelectedEdge(startToLamp)
        document.setEnabled(false, for: ["notify"])
        #expect(document.selectedEdge == startToLamp, "an edit that keeps the edge keeps the selection")

        document.deleteActions(["start"], reconnecting: false)
        #expect(document.selectedEdge == nil)
    }

    @Test("the edge selection clears when undo removes the edge")
    func clearsOnUndo() throws {
        let document = try UITest.document()
        let added = Edge(from: "start", to: "notify")
        document.connect(added)
        document.setSelectedEdge(added)
        document.undo()
        #expect(!document.flow.edges.contains(added))
        #expect(document.selectedEdge == nil)
    }

    @Test("Edit › Delete is enabled for nodes or an edge, disabled for nothing")
    func deleteEnablement() throws {
        let document = try UITest.document()
        #expect(!document.canDeleteSelection)
        document.setSelectedEdge(lampToNotify)
        #expect(document.canDeleteSelection)
        document.setSelectedEdge(nil)
        #expect(!document.canDeleteSelection)
        document.setSelection(["lamp"])
        #expect(document.canDeleteSelection)
    }

    @Test("⌫ with nothing selected records nothing")
    func deleteNothing() throws {
        let document = try UITest.document()
        let before = document.flow
        document.deleteSelection(reconnecting: true)
        #expect(document.flow == before)
        #expect(!document.canUndo)
    }
}
