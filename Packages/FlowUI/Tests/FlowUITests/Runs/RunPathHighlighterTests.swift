// RunPathHighlighterTests — the run → canvas overlay mapping (DESIGN §9, D-23) over the runner fixtures' shapes.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("RunPathHighlighter")
struct RunPathHighlighterTests {
    @Test("fan-out: every branch on path, every edge accent, unexecuted nothing")
    func fanOut() throws {
        let flow = try RunsFixture.load("fan-out")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        run.add("branch_a", after: root)
        run.add("branch_b", after: root)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(Set(overlay.nodes.keys) == ["sensor_reading", "branch_a", "branch_b"])
        #expect(overlay.edges == [
            Edge(from: "sensor_reading", to: "branch_a"): .onPath,
            Edge(from: "sensor_reading", to: "branch_b"): .onPath,
        ])
        #expect(overlay.nodes["branch_c"] == nil)
        #expect(!overlay.isLive)
        #expect(overlay.runID == run.run.id)
    }

    @Test("fan-in: both arrivals light their edge; the node shows the last arrival")
    func fanIn() throws {
        let flow = try RunsFixture.load("fan-in")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        let left = run.add("left", after: root)
        let right = run.add("right", after: root)
        run.add("alert", after: left)
        run.add("alert", after: right, status: .failed)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.edges[Edge(from: "left", to: "alert")] == .onPath)
        #expect(overlay.edges[Edge(from: "right", to: "alert")] == .error)
        #expect(overlay.nodes["alert"]?.status == .failed)
        #expect(overlay.edges.count == 4)
    }

    @Test("error port: the error edge is on path, the failed node carries its error and the edge into it is danger")
    func errorPort() throws {
        let flow = try RunsFixture.load("error-port")
        var run = RunBuilder(flow: flow, status: .failed)
        let root = run.add("sensor_reading")
        let fetch = run.add("fetch_weather", after: root, status: .failed)
        run.add("on_failure", after: fetch, port: .error)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.edges[Edge(from: "sensor_reading", to: "fetch_weather")] == .error)
        #expect(overlay.edges[Edge(from: "fetch_weather", port: .error, to: "on_failure")] == .onPath)
        #expect(overlay.edges[Edge(from: "fetch_weather", to: "on_success")] == nil)
        #expect(overlay.nodes["fetch_weather"]?.error?.code == "boom")
        #expect(overlay.nodes["on_success"] == nil)
    }

    @Test("retry: several attempts, the last one wins for the node and the edge")
    func retry() throws {
        let flow = try RunsFixture.load("retry")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        run.add("lamp_on", after: root, status: .failed, attempt: 1)
        run.add("lamp_on", after: root, status: .failed, attempt: 2)
        let last = run.add("lamp_on", after: root, status: .succeeded, attempt: 3)
        run.add("after_lamp", after: last)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.nodes["lamp_on"]?.status == .succeeded)
        #expect(overlay.nodes["lamp_on"]?.error == nil)
        #expect(overlay.edges[Edge(from: "sensor_reading", to: "lamp_on")] == .onPath)
        #expect(overlay.edges[Edge(from: "lamp_on", to: "after_lamp")] == .onPath)
    }

    @Test("condition: only the taken port's edge is on path")
    func conditionBranches() throws {
        let flow = try RunsFixture.load("condition-branches")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        let check = run.add("is_hot", after: root)
        run.add("when_hot", after: check, port: .true)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.edges[Edge(from: "is_hot", port: .true, to: "when_hot")] == .onPath)
        #expect(overlay.edges[Edge(from: "is_hot", port: .false, to: "when_cool")] == nil)
        #expect(overlay.nodes["when_cool"] == nil)
    }

    @Test("live delay: the edge into the running node is live, with no duration")
    func liveDelay() throws {
        let flow = try RunsFixture.load("delay")
        var run = RunBuilder(flow: flow, status: .running)
        let root = run.add("sensor_reading")
        run.add("wait_2s", after: root, status: .running)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.isLive)
        #expect(overlay.edges[Edge(from: "sensor_reading", to: "wait_2s")] == .live)
        #expect(overlay.nodes["wait_2s"]?.status == .running)
        #expect(overlay.nodes["wait_2s"]?.durationMilliseconds == nil)
        let finished = RunPathHighlighter.overlay(
            run: run.run, executions: run.executions, flow: flow, isLive: false
        )
        #expect(finished.edges[Edge(from: "sensor_reading", to: "wait_2s")] == .onPath)
    }

    @Test("aborted: the edge into a cancelled step is aborted")
    func aborted() throws {
        let flow = try RunsFixture.load("delay")
        var run = RunBuilder(flow: flow, status: .aborted)
        let root = run.add("sensor_reading")
        run.add("wait_2s", after: root, status: .cancelled)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.edges[Edge(from: "sensor_reading", to: "wait_2s")] == .aborted)
        #expect(overlay.nodes["wait_2s"]?.status == .cancelled)
    }

    @Test("Send to Flow: the child run's executions are ignored")
    func sendToFlowChild() throws {
        let flow = try RunsFixture.load("send-to-flow")
        let child = try RunsFixture.load("send-to-flow-child")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        let call = run.add("call_child", after: root)
        run.add("use_result", after: call)
        var childRun = RunBuilder(flow: child)
        let childRoot = try childRun.add(#require(child.actions.first?.slug))
        try childRun.add(#require(child.actions.last?.slug), after: childRoot)
        let overlay = RunPathHighlighter.overlay(
            run: run.run, executions: run.executions + childRun.executions, flow: flow
        )
        #expect(Set(overlay.nodes.keys) == ["sensor_reading", "call_child", "use_result"])
        #expect(overlay.edges.count == 2)
    }

    @Test("a renamed action is found by id; a deleted edge is not drawn")
    func renamedAndDeleted() throws {
        var flow = try RunsFixture.load("retry")
        var run = RunBuilder(flow: flow)
        let root = run.add("sensor_reading")
        let lamp = run.add("lamp_on", after: root)
        run.add("after_lamp", after: lamp)
        let index = try #require(flow.actions.firstIndex { $0.slug == "lamp_on" })
        flow.actions[index].slug = "porch_lamp"
        flow.edges = [Edge(from: "sensor_reading", to: "porch_lamp")]
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.nodes["porch_lamp"]?.status == .succeeded)
        #expect(overlay.nodes["lamp_on"] == nil)
        #expect(overlay.edges == [Edge(from: "sensor_reading", to: "porch_lamp"): .onPath])
    }

    @Test("a disabled action in between lights both edges around it")
    func disabledPassThrough() {
        let flow = Flow(
            slug: "pass", name: "Pass",
            actions: [
                Action(slug: "start", type: .schedule, name: "Start"),
                Action(slug: "skip", type: .transform, name: "Skip", enabled: false),
                Action(slug: "end", type: .notify, name: "End"),
            ],
            edges: [Edge(from: "start", to: "skip"), Edge(from: "skip", to: "end")]
        )
        var run = RunBuilder(flow: flow)
        let root = run.add("start")
        run.add("end", after: root)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        #expect(overlay.edges == [Edge(from: "start", to: "skip"): .onPath, Edge(from: "skip", to: "end"): .onPath])
        #expect(overlay.nodes["skip"] == nil)
    }

    @Test("node durations and errors come from the chosen execution")
    func nodeDetails() throws {
        let flow = try RunsFixture.load("error-port")
        var run = RunBuilder(flow: flow, status: .failed)
        let root = run.add("sensor_reading")
        run.add("fetch_weather", after: root, status: .failed)
        let overlay = RunPathHighlighter.overlay(run: run.run, executions: run.executions, flow: flow)
        let node = try #require(overlay.nodes["fetch_weather"])
        #expect(abs((node.durationMilliseconds ?? 0) - 5) < 0.01)
        #expect(CanvasRunStyle.node("fetch_weather", in: overlay).tooltip == "boom: It broke.")
        #expect(CanvasRunStyle.node("on_success", in: overlay).isDimmed)
    }
}
