// CanvasPreviewHostTests — the in-memory host behind previews and the interactive harness, and the
// toolbar's `CanvasCommands` proxy.

import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas preview host")
@MainActor
struct CanvasPreviewHostTests {
    @Test("Splice turns A → C into A → B → C (DESIGN §5 Insert between)")
    func splice() {
        let host = CanvasPreviewHost(flow: CanvasSceneDiffTests.base)
        host.addAction(.delay, at: CGPoint(x: 400, y: 300), connectingFrom: nil)
        let added = host.selection.first
        #expect(added == "delay")
        host.splice("delay", into: Edge(from: "b", port: .false, to: "d"))
        #expect(!host.flow.edges.contains(Edge(from: "b", port: .false, to: "d")))
        #expect(host.flow.edges.contains(Edge(from: "b", port: .false, to: "delay")))
        #expect(host.flow.edges.contains(Edge(from: "delay", to: "d")))
    }

    @Test("Delete reconnects through (D-04); duplicate offsets 24 pt with fresh slugs and inner edges")
    func deleteAndDuplicate() {
        let host = CanvasPreviewHost(flow: CanvasSceneDiffTests.base)
        host.duplicateActions(["b", "c"])
        #expect(host.flow.action("b_2")?.position == Point(x: 24, y: 224))
        #expect(host.flow.edges.contains(Edge(from: "b_2", port: .true, to: "c_2")))
        #expect(host.selection == ["b_2", "c_2"])
        host.deleteActions(["b"], reconnecting: true)
        #expect(host.flow.edges.contains(Edge(from: "a", to: "c")))
        #expect(host.flow.edges.contains(Edge(from: "a", to: "d")))
    }

    @Test("A port drag dropped on empty canvas adds a connected node; changes are reported")
    func connectFromPalette() {
        let host = CanvasPreviewHost(flow: CanvasSceneDiffTests.base)
        var changes = 0
        host.onChange = { changes += 1 }
        host.presentPalette(at: CGPoint(x: 0, y: 800), connectingFrom: CanvasPortRef(slug: "c", port: .error))
        #expect(host.flow.edges.contains(Edge(from: "c", port: .error, to: "delay")))
        #expect(changes == 1)
        #expect(host.log.last == "add delay")
    }

    @Test("Run from here marks the reachable nodes and their edges (a fake D-23 overlay)")
    func fakeRun() {
        let host = CanvasPreviewHost(flow: CanvasSceneDiffTests.base)
        host.runFlow(from: "b")
        let overlay = host.runOverlay
        #expect(Set(overlay?.nodes.keys.map(\.self) ?? []) == ["b", "c", "d"])
        #expect(overlay?.edges[Edge(from: "b", port: .true, to: "c")] == .onPath)
        #expect(overlay?.edges[Edge(from: "a", to: "b")] == nil)
        host.clearRun()
        #expect(host.runOverlay == nil)
    }

    @Test("CanvasCommands shows the zoom as a percentage and forwards to its target")
    func commands() {
        final class Target: CanvasCommandTarget {
            var calls: [String] = []
            func fitToScreen(animated _: Bool) {
                calls.append("fit")
            }

            func zoomIn() {
                calls.append("in")
            }

            func zoomOut() {
                calls.append("out")
            }

            func zoom(to scale: CGFloat, animated _: Bool) {
                calls.append("zoom \(scale)")
            }

            func center(on slug: Slug, animated _: Bool) {
                calls.append("center \(slug)")
            }
        }
        let commands = CanvasCommands()
        let target = Target()
        commands.target = target
        commands.fitToScreen()
        commands.zoomIn()
        commands.zoomOut()
        commands.zoom(to: 0.5)
        commands.center(on: "a")
        #expect(target.calls == ["fit", "in", "out", "zoom 0.5", "center a"])
        commands.zoomDidChange(0.426)
        #expect(commands.zoomPercentText == "43%")
    }
}
