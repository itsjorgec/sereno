// EditorDocumentCanvasHostTests — every CanvasHost mutation (ADR 0027 §4; DESIGN §5, §6; D-04, D-06, D-07, D-10).

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Editor document — canvas host")
@MainActor
struct EditorDocumentCanvasHostTests {
    @Test("connect adds a legal edge and ignores duplicates")
    func connectLegal() throws {
        let document = try UITest.document()
        document.connect(Edge(from: "start", to: "notify"))
        #expect(document.flow.edges.contains(Edge(from: "start", to: "notify")))
        let count = document.flow.edges.count
        document.connect(Edge(from: "start", to: "notify"))
        #expect(document.flow.edges.count == count)
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("connect rejects a self-edge, an edge into a trigger, a trigger's error port and a port the type lacks")
    func connectIllegal() throws {
        let document = try UITest.document()
        let before = document.flow
        document.connect(Edge(from: "lamp", to: "lamp"))
        document.connect(Edge(from: "lamp", to: "start"))
        document.connect(Edge(from: "start", port: .error, to: "notify"))
        document.connect(Edge(from: "lamp", port: .true, to: "notify"))
        document.connect(Edge(from: "ghost", to: "notify"))
        #expect(document.flow == before)
        #expect(!document.canUndo)
    }

    @Test("deleteEdge and disconnectAllInputs (D-07)")
    func edgeRemoval() throws {
        let document = try UITest.document()
        document.connect(Edge(from: "start", to: "notify"))
        document.deleteEdge(Edge(from: "lamp", to: "notify"))
        #expect(document.flow.edgeSet() == [Edge(from: "start", to: "lamp"), Edge(from: "start", to: "notify")])
        document.disconnectAllInputs(of: "notify")
        #expect(document.flow.edgeSet() == [Edge(from: "start", to: "lamp")])
    }

    @Test("splice: A → C with B dropped on it becomes A → B → C")
    func splice() throws {
        var flow = UITest.chain()
        flow.actions.append(Action(slug: "wait", type: .delay, name: "Wait", position: Point(x: 400, y: 200)))
        let document = try UITest.document(flow)
        document.splice("wait", into: Edge(from: "lamp", to: "notify"))
        #expect(document.flow.edgeSet() == [
            Edge(from: "start", to: "lamp"), Edge(from: "lamp", to: "wait"), Edge(from: "wait", to: "notify"),
        ])
        #expect(document.undoStack.undoCount == 1)
    }

    @Test("splice keeps the edge's port, leaves on a condition's first port, and refuses triggers and endpoints")
    func spliceRules() throws {
        var flow = UITest.chain()
        flow.actions.append(Action(slug: "check", type: .condition, name: "Check", position: Point(x: 400, y: 0)))
        flow.actions.append(Action(slug: "hook", type: .webhook, name: "Hook", position: Point(x: 800, y: 0)))
        let document = try UITest.document(flow)
        let before = document.flow
        document.splice("hook", into: Edge(from: "lamp", to: "notify"))
        document.splice("lamp", into: Edge(from: "lamp", to: "notify"))
        document.splice("check", into: Edge(from: "start", to: "notify"))
        #expect(document.flow == before)
        document.splice("check", into: Edge(from: "lamp", to: "notify"))
        #expect(document.flow.edges.contains(Edge(from: "check", port: .true, to: "notify")))
    }

    @Test("⌫ reconnects through (D-04), ⇧⌫ leaves the gap")
    func deleteReconnectingVersusGap() throws {
        let reconnecting = try UITest.document()
        reconnecting.deleteActions(["lamp"], reconnecting: true)
        #expect(reconnecting.flow.edgeSet() == [Edge(from: "start", to: "notify")])
        let gap = try UITest.document()
        gap.deleteActions(["lamp"], reconnecting: false)
        #expect(gap.flow.edges.isEmpty)
        #expect(gap.flow.actions.map(\.slug) == ["start", "notify"])
    }

    @Test("deleting a run of nodes reconnects across all of them, in one undo entry")
    func deleteChain() throws {
        var flow = UITest.chain()
        flow.actions.append(Action(slug: "tail", type: .store, name: "Tail", position: Point(x: 0, y: 420)))
        flow.edges.append(Edge(from: "notify", to: "tail"))
        let document = try UITest.document(flow)
        document.deleteActions(["lamp", "notify"], reconnecting: true)
        #expect(document.flow.edgeSet() == [Edge(from: "start", to: "tail")])
        document.undo()
        #expect(document.flow == flow)
    }

    @Test("⌘D copies with fresh unique slugs, offset 24 pt, edges and references among the copies")
    func duplicate() throws {
        let document = try UITest.document()
        document.duplicateActions(["lamp", "notify"])
        document.duplicateActions(["lamp"])
        let slugs = document.flow.actions.map(\.slug.rawValue)
        #expect(slugs == ["start", "lamp", "notify", "lamp_copy", "notify_copy", "lamp_copy_2"])
        #expect(Set(slugs).count == slugs.count)
        let copy = try #require(document.flow.action("lamp_copy"))
        #expect(copy.position == Point(x: 24, y: 164))
        #expect(copy.id != document.flow.action("lamp")?.id)
        #expect(document.flow.edges.contains(Edge(from: "lamp_copy", to: "notify_copy")))
        #expect(document.flow.action("notify_copy")?.config["title"] == "{{ lamp_copy.on }}")
        #expect(document.flow.action("notify_copy")?.config["body"] == "{{ start.fired_at }}")
        #expect(document.selection == ["lamp_copy_2"])
    }

    @Test("enable/disable, Flow return (D-06) and notes")
    func toggles() throws {
        let clock = UITest.Clock()
        let document = try UITest.document(clock: clock)
        document.setEnabled(false, for: ["lamp", "notify"])
        #expect(document.flow.actions.filter { !$0.enabled }.count == 2)
        document.setReturnAction("lamp")
        #expect(document.flow.returnAction == "lamp")
        document.setReturnAction("ghost")
        #expect(document.flow.returnAction == "lamp")
        document.setReturnAction(nil)
        #expect(document.flow.returnAction == nil)
        document.setNotes("lamp", to: "a")
        clock.advance(0.1)
        document.setNotes("lamp", to: "ab")
        #expect(document.flow.action("lamp")?.notes == "ab")
        #expect(document.undoStack.undoCount == 4)
    }

    @Test("rename: the slug follows the name and references follow the slug, until the slug was edited by hand")
    func rename() throws {
        let document = try UITest.document()
        document.setSelection(["lamp"])
        document.rename("lamp", to: "Porch Light")
        let renamed = try #require(document.flow.action("porch_light"))
        #expect(renamed.name == "Porch Light")
        #expect(document.flow.action("notify")?.config["title"] == "{{ porch_light.on }}")
        #expect(document.flow.edges.contains(Edge(from: "porch_light", to: "notify")))
        #expect(document.selection == ["porch_light"])
        document.rename("notify", to: "Start")
        #expect(document.flow.action("start_2")?.name == "Start")

        var handEdited = UITest.chain()
        handEdited.actions[1].slug = "custom"
        handEdited.edges = []
        let other = try UITest.document(handEdited)
        other.rename("custom", to: "Something Else")
        #expect(other.flow.action("custom")?.name == "Something Else")
    }

    @Test("a tray drop places at the point; a palette with no anchor cascades to the nearest free spot (D-10)")
    func addActionPlacement() throws {
        let document = try UITest.document()
        let occupied = CGPoint(x: 140, y: 28) // the centre of `start`
        let exact = document.addAction(.delay, at: occupied, connectingFrom: nil, placement: .exact)
        #expect(document.flow.action(exact)?.position == Point(x: 0, y: 0))
        document.undo()
        document.viewSize = CGSize(width: 280, height: 56)
        document.presentPalette()
        document.choosePaletteItem(.delay)
        let cascaded = try #require(document.flow.action("delay"))
        #expect(cascaded.position != Point(x: 0, y: 0))
        #expect(!FlowPlacement.collides(cascaded.position, in: UITest.chain()))
        #expect(cascaded.position.x == cascaded.position.y) // down-right steps from the origin
        #expect(document.paletteRequest == nil)
    }

    @Test("addAction derives unique slugs, selects the node and auto-connects from a port")
    func addActionConnects() throws {
        let document = try UITest.document()
        let first = document.addAction(
            .transform, at: CGPoint(x: 600, y: 600), connectingFrom: CanvasPortRef(slug: "notify", port: .default),
            placement: .exact
        )
        #expect(first == "transform")
        #expect(document.flow.edges.contains(Edge(from: "notify", to: "transform")))
        document.addAction(.transform, at: CGPoint(x: 900, y: 600), connectingFrom: nil)
        #expect(document.flow.action("transform_2") != nil)
        #expect(document.selection == ["transform_2"])
        let trigger = document.addAction(
            .webhook, at: CGPoint(x: 900, y: 900), connectingFrom: CanvasPortRef(slug: "notify", port: .default),
            placement: .exact
        )
        #expect(!document.flow.edges.contains { $0.to == trigger })
    }

    @Test("Insert action… on an edge adds and splices in one undo entry")
    func insertPalette() throws {
        let document = try UITest.document()
        document.presentInsertPalette(on: Edge(from: "lamp", to: "notify"))
        document.choosePaletteItem(.delay)
        #expect(document.flow.edgeSet() == [
            Edge(from: "start", to: "lamp"), Edge(from: "lamp", to: "delay"), Edge(from: "delay", to: "notify"),
        ])
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.flow.actions.map(\.slug) == ["start", "lamp", "notify"])
        #expect(document.flow.edgeSet() == UITest.chain().edgeSet())
    }

    @Test("a port drag dropped on empty canvas opens the anchored palette and connects the chosen node")
    func anchoredPalette() throws {
        let document = try UITest.document()
        document.presentPalette(at: CGPoint(x: 540, y: 500), connectingFrom: CanvasPortRef(slug: "lamp", port: .error))
        document.choosePaletteItem(.notify)
        let added = try #require(document.flow.action("notify_2"))
        #expect(added.position == Point(x: 400, y: 472))
        #expect(document.flow.edges.contains(Edge(from: "lamp", port: .error, to: "notify_2")))
    }

    @Test("commands route to the handler")
    func commands() throws {
        final class Recorder: EditorCommandHandling {
            var calls: [String] = []
            func runFlow(_: FlowID, from slug: Slug?) {
                calls.append("run:\(slug?.rawValue ?? "-")")
            }

            func testAction(_: FlowID, slug: Slug) {
                calls.append("test:\(slug)")
            }

            func openDevice(_: FlowID, slug: Slug) {
                calls.append("device:\(slug)")
            }

            func focusInspector() {
                calls.append("inspector")
            }
        }
        let recorder = Recorder()
        let document = try UITest.document()
        document.commands = recorder
        document.runFlow(from: nil)
        document.runFlow(from: "lamp")
        document.testAction("lamp")
        document.openDevice(for: "lamp")
        document.focusInspector()
        #expect(recorder.calls == ["run:-", "run:lamp", "test:lamp", "device:lamp", "inspector"])
        #expect(document.inspectorFocusRequest == 1)
    }
}
