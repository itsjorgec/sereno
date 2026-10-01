// RunsModelTests — the runs drawer's model against an in-memory runtime (ADR 0027 §6): scope (D-26), paging,
// filters (D-25), selection (D-22, D-24), the canvas overlay, live events and re-run.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Runs model")
@MainActor
struct RunsModelTests {
    /// A running runtime with `flows` saved, an app model that opened the first, and a runs model.
    @MainActor
    final class Harness {
        let runtime: AppRuntime
        let app: AppModel
        let runs: RunsModel
        let flows: [Flow]

        init(runtime: AppRuntime, app: AppModel, runs: RunsModel, flows: [Flow]) {
            self.runtime = runtime
            self.app = app
            self.runs = runs
            self.flows = flows
        }

        func record(_ builder: RunBuilder) async throws {
            let repository = try #require(await runtime.runRepository)
            try await repository.recordRunStarted(builder.run)
            for execution in builder.executions {
                try await repository.recordExecutionFinished(execution)
            }
            try await repository.recordRunFinished(builder.run)
        }

        func stop() async {
            runs.stop()
            await app.stop()
            await runtime.stop()
        }
    }

    func harness(_ flows: [Flow] = [UITest.chain()]) async throws -> Harness {
        let runtime = UITest.runtime()
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        var saved: [Flow] = []
        for flow in flows {
            try await saved.append(repository.save(flow, at: UITest.t0))
        }
        let app = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        app.start()
        await app.waitUntilLoaded()
        app.open(saved[0].id)
        let runs = RunsModel(app: app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        return Harness(runtime: runtime, app: app, runs: runs, flows: saved)
    }

    /// `start → lamp → notify` with `lamp` failing.
    func failingRun(_ flow: Flow, minutesAgo: Double = 1) -> RunBuilder {
        var run = RunBuilder(flow: flow, status: .failed, startedAt: UITest.t0.addingTimeInterval(-minutesAgo * 60))
        let root = run.add("start")
        run.add("lamp", after: root, status: .failed)
        return run
    }

    func okRun(_ flow: Flow, minutesAgo: Double) -> RunBuilder {
        var run = RunBuilder(flow: flow, startedAt: UITest.t0.addingTimeInterval(-minutesAgo * 60))
        let root = run.add("start")
        let lamp = run.add("lamp", after: root)
        run.add("notify", after: lamp)
        return run
    }

    @Test("open-Flow scope lists that Flow's runs newest first; all-Flows lists every Flow's")
    func scope() async throws {
        let other = Flow(slug: "other", name: "Other", actions: UITest.chain().actions, edges: UITest.chain().edges)
        let h = try await harness([UITest.chain(), other])
        try await h.record(okRun(h.flows[0], minutesAgo: 5))
        try await h.record(failingRun(h.flows[0], minutesAgo: 1))
        try await h.record(okRun(h.flows[1], minutesAgo: 3))
        h.runs.start()
        await h.runs.settle()
        #expect(h.runs.scope == .flow(h.flows[0].id))
        #expect(h.runs.rows.map(\.run.status) == [.failed, .succeeded])
        h.app.drawerScope = .allFlows
        h.runs.syncScope()
        await h.runs.settle()
        #expect(h.runs.rows.count == 3)
        #expect(h.runs.rows.map(\.run.flowID) == [h.flows[0].id, h.flows[1].id, h.flows[0].id])
        h.app.drawerScope = .openFlow
        h.app.open(nil)
        h.runs.syncScope()
        #expect(h.runs.scope == .none)
        #expect(h.runs.rows.isEmpty)
        await h.stop()
    }

    @Test("paging: 50 per page, same-millisecond ties on the boundary are neither lost nor repeated")
    func paging() async throws {
        let h = try await harness()
        for index in 0 ..< 120 {
            // Runs 48–52 share one millisecond, straddling the first page boundary.
            let offset = (48 ... 52).contains(index) ? 48.0 : Double(index)
            var run = RunBuilder(flow: h.flows[0], startedAt: UITest.t0.addingTimeInterval(-offset))
            run.add("start")
            try await h.record(run)
        }
        h.runs.start()
        await h.runs.settle()
        #expect(h.runs.rows.count == 50)
        #expect(h.runs.hasMore)
        h.runs.loadMore()
        await h.runs.settle()
        h.runs.loadMore()
        await h.runs.settle()
        #expect(h.runs.rows.count == 120)
        #expect(Set(h.runs.rows.map(\.id)).count == 120)
        #expect(!h.runs.hasMore)
        await h.stop()
    }

    @Test("filters: one status goes to the store, several are applied here; action type and date narrow too")
    func filters() async throws {
        let h = try await harness()
        try await h.record(okRun(h.flows[0], minutesAgo: 60 * 24 * 3))
        try await h.record(failingRun(h.flows[0], minutesAgo: 1))
        h.runs.start()
        await h.runs.settle()
        #expect(h.runs.actionTypeChoices == [.schedule, .transform, .notify])
        h.runs.filters.statuses = [.failed]
        await h.runs.settle()
        #expect(h.runs.visibleRows.map(\.run.status) == [.failed])
        h.runs.filters.statuses = [.succeeded, .aborted]
        await h.runs.settle()
        #expect(h.runs.visibleRows.map(\.run.status) == [.succeeded])
        h.runs.filters = RunFilters(actionType: .notify)
        await h.runs.settle()
        #expect(h.runs.visibleRows.map(\.run.status) == [.succeeded])
        h.runs.filters = RunFilters(date: .today)
        await h.runs.settle()
        #expect(h.runs.visibleRows.map(\.run.status) == [.failed])
        h.runs.filters = RunFilters(statuses: [])
        #expect(h.runs.visibleRows.isEmpty)
        await h.stop()
    }

    @Test("selecting a run: D-22 picks the failed step on the Error tab, sets the overlay, clears the test result")
    func selection() async throws {
        let h = try await harness()
        let failing = failingRun(h.flows[0])
        try await h.record(failing)
        h.runs.start()
        await h.runs.settle()
        let tested = await h.runtime.testAction(flowID: h.flows[0].id, actionID: ActionID())
        h.app.lastTestResult = ("lamp", tested)
        h.runs.select(failing.run.id)
        await h.runs.settle()
        #expect(h.app.lastTestResult == nil)
        #expect(h.runs.selectedExecutions.count == 2)
        #expect(h.runs.selectedStep?.slug == "lamp")
        #expect(h.runs.eventTab == .error)
        let overlay = try #require(h.app.runOverlay)
        #expect(overlay.runID == failing.run.id)
        #expect(overlay.edges[Edge(from: "start", to: "lamp")] == .error)
        h.runs.selectStep(h.runs.steps.first?.id)
        #expect(h.runs.selectedStep?.slug == "start")
        #expect(h.runs.eventTab == .output)
        h.runs.select(nil)
        #expect(h.app.runOverlay == nil)
        #expect(h.runs.selectedStep == nil)
        await h.stop()
    }

    @Test("closing the drawer clears the overlay; a canvas node selects its step")
    func closeAndCanvas() async throws {
        let h = try await harness()
        let run = okRun(h.flows[0], minutesAgo: 1)
        try await h.record(run)
        h.runs.start()
        await h.runs.settle()
        h.runs.select(run.run.id)
        await h.runs.settle()
        #expect(h.runs.selectedStep?.slug == "notify")
        h.runs.canvasSelectionChanged(["lamp"])
        #expect(h.runs.selectedStep?.slug == "lamp")
        h.runs.canvasSelectionChanged(["lamp", "start"])
        #expect(h.runs.selectedStep?.slug == "lamp")
        #expect(h.app.runOverlay != nil)
        h.runs.stop()
        #expect(h.app.runOverlay == nil)
        #expect(h.runs.selectedRunID == nil)
        await h.app.stop()
        await h.runtime.stop()
    }

    @Test("all-Flows mode: selecting another Flow's run opens that Flow and draws its path")
    func allFlowsOpensFlow() async throws {
        let other = Flow(slug: "other", name: "Other", actions: UITest.chain().actions, edges: UITest.chain().edges)
        let h = try await harness([UITest.chain(), other])
        let run = okRun(h.flows[1], minutesAgo: 1)
        try await h.record(run)
        h.app.openRunsDrawer()
        h.runs.start()
        await h.runs.settle()
        h.runs.select(run.run.id)
        await h.runs.settle()
        #expect(h.app.openFlowID == h.flows[1].id)
        #expect(h.app.runOverlay?.runID == run.run.id)
        #expect(h.runs.scope == .allFlows)
        await h.stop()
    }

    @Test("live: runStarted inserts a running row that ticks; executions fold in; runFinished finalises")
    func liveEvents() async throws {
        let h = try await harness()
        var now = UITest.t0
        let runs = RunsModel(app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { now })
        runs.start()
        await runs.settle()
        var live = RunBuilder(flow: h.flows[0], status: .running)
        runs.handle(.runStarted(live.run, flowSlug: "evening"))
        #expect(runs.rows.first?.run.status == .running)
        #expect(runs.rows.first.map { RunRowText.trigger($0, flow: h.flows[0]) } == "Start")
        now = UITest.t0.addingTimeInterval(2)
        runs.tick()
        #expect(runs.rows.first?.durationMilliseconds(now: runs.now) == 2000)
        runs.select(live.run.id)
        let root = live.add("start", input: ["synthetic": true])
        try runs.handle(.executionFinished(#require(live.executions.last), flowSlug: "evening"))
        #expect(runs.rows.first.map { RunRowText.trigger($0, flow: h.flows[0]) } == "Run now")
        live.add("lamp", after: root, status: .running)
        try runs.handle(.executionFinished(#require(live.executions.last), flowSlug: "evening"))
        #expect(runs.selectedStep?.slug == "lamp")
        #expect(h.app.runOverlay?.edges[Edge(from: "start", to: "lamp")] == .live)
        var done = live.run
        done.status = .succeeded
        done.finishedAt = UITest.t0.addingTimeInterval(3)
        runs.handle(.runFinished(done, flowSlug: "evening"))
        #expect(runs.rows.first?.run.status == .succeeded)
        #expect(h.app.runOverlay?.isLive == false)
        let elsewhere = Run(flowID: FlowID(), flowVersion: 1, startedAt: UITest.t0)
        runs.handle(.runStarted(elsewhere, flowSlug: "x"))
        #expect(runs.rows.count == 1)
        runs.stop()
        await h.stop()
    }

    @Test("re-run with this event: the new run is selected when it appears")
    func rerun() async throws {
        let h = try await harness()
        let original = okRun(h.flows[0], minutesAgo: 1)
        try await h.record(original)
        h.runs.start()
        await h.runs.settle()
        h.runs.select(original.run.id)
        h.runs.rerunSelected()
        try await UITest.waitUntil("re-run selected") {
            h.runs.selectedRunID != nil && h.runs.selectedRunID != original.run.id
        }
        #expect(h.runs.rows.count == 2)
        #expect(h.runs.pendingSelection == nil)
        await h.stop()
    }

    @Test("a pending selection is honoured by the next page load too")
    func pendingSelectionOnLoad() async throws {
        let h = try await harness()
        let run = okRun(h.flows[0], minutesAgo: 1)
        try await h.record(run)
        h.runs.awaitSelection(of: run.run.id)
        #expect(h.runs.selectedRunID == nil)
        h.runs.start()
        await h.runs.settle()
        #expect(h.runs.selectedRunID == run.run.id)
        await h.stop()
    }
}
