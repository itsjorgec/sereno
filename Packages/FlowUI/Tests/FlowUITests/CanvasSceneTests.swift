// CanvasSceneTests — the renderer-independent canvas contract (geometry, scene, viewport, spatial index,
// perf statistics) against DESIGN §3–§5 and the PRD §11.11 fixture.

import CoreGraphics
import FlowEngine
import FlowUI
import Foundation
import Testing

@Suite("Canvas contract")
struct CanvasSceneTests {
    static let fixtureURL: URL = {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent() // FlowUITests/
            .deletingLastPathComponent() // Tests/
            .deletingLastPathComponent() // FlowUI/
            .deletingLastPathComponent() // Packages/
            .deletingLastPathComponent() // repo root
        return repoRoot.appendingPathComponent("Fixtures/perf-500x800.flow.json")
    }()

    static let perfScene: CanvasScene = {
        do {
            return try CanvasScene.load(from: fixtureURL)
        } catch {
            Issue.record("Cannot load the perf fixture: \(error)")
            return CanvasScene(nodes: [], edges: [])
        }
    }()

    @Test("The perf fixture lays out as 500 nodes and 800 edges")
    func perfFixture() {
        let scene = Self.perfScene
        #expect(scene.nodes.count == 500)
        #expect(scene.edges.count == 800)
        #expect(scene.nodes.allSatisfy { $0.frame.width == CanvasGeometry.nodeWidth })
        #expect(scene.nodes.allSatisfy { $0.frame.height == CanvasGeometry.nodeMinHeight })
        #expect(scene.bounds.width > 0 && scene.bounds.height > 0)
        #expect(scene.nodeIndex.count == 500)
    }

    @Test("Cutting the fixture to 100 nodes keeps only the edges between them")
    func prefix() {
        let scene = Self.perfScene.prefix(nodeCount: 100)
        let slugs = Set(scene.nodes.map(\.slug))
        #expect(scene.nodes.count == 100)
        #expect(!scene.edges.isEmpty)
        #expect(scene.edges.allSatisfy { slugs.contains($0.edge.from) && slugs.contains($0.edge.to) })
    }

    @Test("Ports follow DESIGN §3: input top-centre, outputs 56 pt apart, error rightmost, triggers have none")
    func ports() throws {
        var flow = Flow(slug: "t", name: "T")
        flow.actions = [
            Action(slug: "trig", type: .deviceEvent, name: "Trigger", position: Point(x: 0, y: 0)),
            Action(slug: "cond", type: .condition, name: "Cond", position: Point(x: 0, y: 200)),
            Action(slug: "yes", type: .notify, name: "Yes", position: Point(x: -200, y: 400)),
            Action(slug: "no", type: .notify, name: "No", position: Point(x: 200, y: 400), notes: "note"),
            Action(slug: "err", type: .notify, name: "Err", position: Point(x: 400, y: 400)),
        ]
        flow.edges = [
            Edge(from: "trig", to: "cond"),
            Edge(from: "cond", port: .true, to: "yes"),
            Edge(from: "cond", port: .false, to: "no"),
            Edge(from: "cond", port: .error, to: "err"),
        ]
        flow.returnAction = "yes"
        let scene = CanvasScene(flow: flow)

        let trigger = try #require(scene.node("trig"))
        #expect(trigger.inputPort == nil)
        #expect(trigger.outputPorts[.default] == CGPoint(x: 140, y: 56))
        #expect(trigger.outputPorts[.error] == nil)

        let condition = try #require(scene.node("cond"))
        #expect(condition.inputPort == CGPoint(x: 140, y: 200))
        #expect(condition.outputPorts[.true] == CGPoint(x: 112, y: 256))
        #expect(condition.outputPorts[.false] == CGPoint(x: 168, y: 256))
        #expect(condition.outputPorts[.error] == CGPoint(x: 280 - CanvasGeometry.errorPortInset, y: 256))

        #expect(scene.node("yes")?.footer == "Flow return")
        #expect(scene.node("yes")?.frame.height == CanvasGeometry.nodeMinHeight + CanvasGeometry.nodeFooterHeight)
        #expect(scene.node("no")?.footer == "note")
        #expect(scene.node("err")?.outputPorts[.error] == nil)
        #expect(scene.edges.count == 4)
    }

    @Test("Edge tangents are vertical with clamp(|dy|/2, 40, 120), 60 pt minimum when the target is above")
    func edgeControlOffsets() {
        #expect(CanvasGeometry.edgeControlOffset(from: .zero, to: CGPoint(x: 100, y: 20)) == 40)
        #expect(CanvasGeometry.edgeControlOffset(from: .zero, to: CGPoint(x: 100, y: 140)) == 70)
        #expect(CanvasGeometry.edgeControlOffset(from: .zero, to: CGPoint(x: 100, y: 1000)) == 120)
        #expect(CanvasGeometry.edgeControlOffset(from: .zero, to: CGPoint(x: 100, y: -20)) == 60)
        #expect(CanvasGeometry.edgeControlOffset(from: .zero, to: CGPoint(x: 100, y: -400)) == 120)
        let edge = CanvasEdge(edge: Edge(from: "a", to: "b"), start: .zero, end: CGPoint(x: 100, y: 140))
        #expect(edge.control1 == CGPoint(x: 0, y: 70))
        #expect(edge.control2 == CGPoint(x: 100, y: 70))
        #expect(edge.bounds == CGRect(x: -7, y: -7, width: 114, height: 154))
        #expect(!edge.makePath().isEmpty)
    }

    @Test("Edges with a missing endpoint or an invalid port are dropped, not drawn")
    func danglingEdges() {
        var flow = Flow(slug: "t", name: "T")
        flow.actions = [Action(slug: "a", type: .transform, name: "A"), Action(slug: "b", type: .transform, name: "B")]
        flow.edges = [Edge(from: "a", to: "b"), Edge(from: "a", port: .true, to: "b"), Edge(from: "ghost", to: "b")]
        #expect(CanvasScene(flow: flow).edges.count == 1)
    }

    @Test("The spatial index finds nodes by point and by rect in under a millisecond per query")
    func spatialIndex() {
        let scene = Self.perfScene
        for node in scene.nodes {
            let centre = CGPoint(x: node.frame.midX, y: node.frame.midY)
            let ids = scene.nodeSpatialIndex.ids(containing: centre)
            #expect(ids.contains(scene.nodeIndex[node.slug] ?? -1))
        }
        let all = scene.nodeSpatialIndex.ids(intersecting: scene.bounds)
        #expect(Set(all).count == 500)
        #expect(scene.nodeSpatialIndex.ids(containing: CGPoint(x: -10000, y: -10000)).isEmpty)
        #expect(scene.edgeSpatialIndex.ids(intersecting: scene.bounds).count == 800)

        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for node in scene.nodes {
                _ = scene.nodeSpatialIndex.ids(containing: CGPoint(x: node.frame.midX, y: node.frame.midY))
            }
        }
        #expect(elapsed < PerfBudget.scaled(.milliseconds(500)))
    }

    @Test("Viewport maps points both ways, zooms around the anchor, and fit caps at 100% (D-03)")
    func viewport() {
        let viewport = CanvasViewport(scale: 2, offset: CGPoint(x: 10, y: 20))
        #expect(viewport.viewPoint(from: CGPoint(x: 5, y: 5)) == CGPoint(x: 20, y: 30))
        #expect(viewport.canvasPoint(from: CGPoint(x: 20, y: 30)) == CGPoint(x: 5, y: 5))
        #expect(viewport.panned(by: CGPoint(x: 1, y: 1)).offset == CGPoint(x: 11, y: 21))

        let anchor = CGPoint(x: 100, y: 100)
        let before = viewport.canvasPoint(from: anchor)
        let zoomed = viewport.zoomed(by: 1.5, around: anchor)
        #expect(zoomed.scale == 3)
        #expect(abs(zoomed.canvasPoint(from: anchor).x - before.x) < 1e-9)
        #expect(abs(zoomed.canvasPoint(from: anchor).y - before.y) < 1e-9)
        #expect(viewport.zoomed(by: 100, around: anchor).scale == CanvasGeometry.zoomMax)
        #expect(viewport.zoomed(by: 0.0001, around: anchor).scale == CanvasGeometry.zoomMin)

        let small = CanvasViewport.fitting(
            CGRect(x: 0, y: 0, width: 100, height: 100),
            in: CGSize(width: 1000, height: 1000)
        )
        #expect(small.scale == 1)
        #expect(small.offset == CGPoint(x: 450, y: 450))
        let large = CanvasViewport.fitting(Self.perfScene.bounds, in: CGSize(width: 1200, height: 800))
        #expect(large.scale < 1 && large.scale >= CanvasGeometry.zoomMin)
        let visible = large.visibleCanvasRect(in: CGRect(x: 0, y: 0, width: 1200, height: 800))
        #expect(visible.contains(Self.perfScene.bounds))
        #expect(CanvasViewport.fitting(.zero, in: CGSize(width: 10, height: 10)) == .identity)
    }

    @Test("Frame and latency statistics use nearest-rank percentiles and the PRD §11.11 budgets")
    func statistics() throws {
        let jitter = [8.30, 8.33, 8.34, 8.36, 8.33, 8.32]
        let smooth = FrameStats(frameDurationsMs: Array(repeating: jitter, count: 100).flatMap(\.self))
        #expect(smooth.frames == 600)
        #expect(smooth.p99Ms == 8.36)
        #expect(smooth.framesOverBudget == 0)
        #expect(smooth.meetsTarget)
        #expect(abs(smooth.achievedFPS - 120) < 0.5)

        let janky = FrameStats(frameDurationsMs: [8, 8, 8, 8, 8, 8, 8, 12, 16.7, 40])
        #expect(janky.maxMs == 40)
        #expect(janky.framesOverBudget == 2)
        #expect(janky.framesOver60Budget == 1)
        #expect(janky.p95Ms == 40)
        #expect(janky.p50Ms == 8)
        #expect(!janky.meetsTarget)
        #expect(FrameStats(frameDurationsMs: []).meetsTarget == false)

        let hits = LatencyStats(samplesMs: [0.1, 0.2, 0.3, 0.9], nodeHits: 2, edgeHits: 1, portHits: 0, misses: 1)
        #expect(hits.p99Ms == 0.9)
        #expect(hits.meetsTarget)
        #expect(!LatencyStats(samplesMs: [1.5], nodeHits: 1, edgeHits: 0, portHits: 0, misses: 0).meetsTarget)

        let report = CanvasPerfReport(
            renderer: "layers",
            recordedAt: Date(timeIntervalSince1970: 0),
            machine: MachineInfo(
                model: "Mac14,6", chip: "Apple M2 Pro", memoryGB: 16, osVersion: "27.0.1",
                displayMaxFPS: 120, displayScale: 2, buildConfiguration: "Release"
            ),
            fixture: "perf-500x800.flow.json",
            nodeCount: 500,
            edgeCount: 800,
            firstPaint100: FirstPaint(nodeCount: 100, edgeCount: 120, milliseconds: 40),
            firstPaint500: FirstPaint(nodeCount: 500, edgeCount: 800, milliseconds: 150),
            pan: smooth,
            zoom: smooth,
            nodeDrag: smooth,
            hitTest: hits,
            residentMemoryDeltaMB: 12
        )
        #expect(report.verdict.meetsAll)
        let data = try CanvasPerfReport.encoder.encode(report)
        let decoded = try CanvasPerfReport.decoder.decode(CanvasPerfReport.self, from: data)
        #expect(decoded == report)
    }
}
