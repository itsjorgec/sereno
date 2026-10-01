// RunsLiveAndPagingTests — the runs drawer on the store's `RunCursor` paging and multi-status filter, and live
// rows from `executionStarted` (7.7, ADR 0027 §3).

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Runs drawer: cursor paging and live rows")
@MainActor
struct RunsLiveAndPagingTests {
    private let support = RunsModelTests()

    private func request(_ filters: RunFilters = RunFilters(), after: Run? = nil, cutoff: Date? = nil)
        -> RunsModel.PageRequest
    {
        RunsModel.PageRequest(scope: .allFlows, filters: filters, after: after, cutoff: cutoff)
    }

    @Test("cursor paging: same-millisecond runs on the page boundary appear once, newest first, ids descending")
    func tiesAppearOnce() async throws {
        let h = try await support.harness()
        for index in 0 ..< 60 {
            // Runs 48–52 share one millisecond, straddling the boundary of a 50-row page.
            let offset = (48 ... 52).contains(index) ? 48.0 : Double(index)
            var run = RunBuilder(flow: h.flows[0], startedAt: UITest.t0.addingTimeInterval(-offset))
            run.add("start")
            try await h.record(run)
        }
        let repository = try #require(await h.runtime.runRepository)
        let first = try await RunsModel.fetch(repository, request())
        #expect(first.rows.count == 50)
        #expect(first.hasMore)
        let second = try await RunsModel.fetch(repository, request(after: first.rows.last?.run))
        #expect(second.rows.count == 10)
        #expect(!second.hasMore)
        let all = (first.rows + second.rows).map(\.run)
        #expect(Set(all.map(\.id)).count == 60)
        let ordered = all.sorted { ($0.startedAt, $0.id.description) > ($1.startedAt, $1.id.description) }
        #expect(all.map(\.id) == ordered.map(\.id))
        await h.stop()
    }

    @Test("the model pages through loadMore on the cursor without losing or repeating a run")
    func modelPages() async throws {
        let h = try await support.harness()
        for index in 0 ..< 110 {
            let offset = index < 55 ? 10.0 : Double(index)
            var run = RunBuilder(flow: h.flows[0], startedAt: UITest.t0.addingTimeInterval(-offset))
            run.add("start")
            try await h.record(run)
        }
        h.runs.start()
        await h.runs.settle()
        #expect(h.runs.rows.count == 50)
        h.runs.loadMore()
        await h.runs.settle()
        h.runs.loadMore()
        await h.runs.settle()
        #expect(Set(h.runs.rows.map(\.id)).count == 110)
        #expect(!h.runs.hasMore)
        await h.stop()
    }

    @Test("several statuses are passed to the store, which returns only those")
    func multiStatusInTheStore() async throws {
        let h = try await support.harness()
        try await h.record(support.okRun(h.flows[0], minutesAgo: 3))
        try await h.record(support.failingRun(h.flows[0], minutesAgo: 2))
        var aborted = RunBuilder(
            flow: h.flows[0], status: .aborted, startedAt: UITest.t0.addingTimeInterval(-60)
        )
        aborted.add("start")
        try await h.record(aborted)
        let repository = try #require(await h.runtime.runRepository)
        let page = try await RunsModel.fetch(repository, request(RunFilters(statuses: [.failed, .aborted])))
        #expect(Set(page.rows.map(\.run.status)) == [.failed, .aborted])
        #expect(page.rows.count == 2)
        let everything = try await RunsModel.fetch(repository, request())
        #expect(everything.rows.count == 3)
        h.runs.start()
        h.runs.filters.statuses = [.succeeded, .failed]
        await h.runs.settle()
        #expect(h.runs.rows.map(\.run.status).sorted { $0.rawValue < $1.rawValue } == [.failed, .succeeded])
        await h.stop()
    }

    @Test("the date filter's lower bound is applied by the store")
    func dateCutoffInTheStore() async throws {
        let h = try await support.harness()
        try await h.record(support.okRun(h.flows[0], minutesAgo: 60 * 24 * 3))
        try await h.record(support.failingRun(h.flows[0], minutesAgo: 1))
        let repository = try #require(await h.runtime.runRepository)
        let cutoff = RunDateFilter.today.cutoff(now: UITest.t0, calendar: .fixed())
        let page = try await RunsModel.fetch(repository, request(cutoff: cutoff))
        #expect(page.rows.map(\.run.status) == [.failed])
        #expect(!page.hasMore)
        await h.stop()
    }

    @Test("executionStarted shows the step as running in the selected run, before it finishes")
    func startedStep() async throws {
        let h = try await support.harness()
        let runs = RunsModel(app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        runs.start()
        await runs.settle()
        var live = RunBuilder(flow: h.flows[0], status: .running)
        runs.handle(.runStarted(live.run, flowSlug: "evening"))
        runs.select(live.run.id)
        let root = live.add("start")
        try runs.handle(.executionFinished(#require(live.executions.last), flowSlug: "evening"))
        live.add("lamp", after: root, status: .running)
        let lamp = try #require(live.executions.last)
        runs.handle(.executionStarted(lamp, flowSlug: "evening"))
        #expect(runs.steps.map(\.slug) == ["start", "lamp"])
        #expect(runs.selectedExecutions.first { $0.id == lamp.id }?.status == .running)
        #expect(runs.selectedStep?.slug == "lamp")
        #expect(h.app.runOverlay?.edges[Edge(from: "start", to: "lamp")] == .live)
        runs.stop()
        await h.stop()
    }

    @Test("a finished event replaces the running step; a late start never rolls it back")
    func startedThenFinished() async throws {
        let h = try await support.harness()
        let runs = RunsModel(app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        runs.start()
        await runs.settle()
        var live = RunBuilder(flow: h.flows[0], status: .running)
        runs.handle(.runStarted(live.run, flowSlug: "evening"))
        runs.select(live.run.id)
        live.add("start", status: .running)
        let started = try #require(live.executions.last)
        runs.handle(.executionStarted(started, flowSlug: "evening"))
        #expect(runs.selectedExecutions.map(\.status) == [.running])
        var finished = started
        finished.status = .succeeded
        finished.output = ["ok": true]
        finished.finishedAt = UITest.t0.addingTimeInterval(1)
        runs.handle(.executionFinished(finished, flowSlug: "evening"))
        #expect(runs.selectedExecutions.map(\.status) == [.succeeded])
        runs.handle(.executionStarted(started, flowSlug: "evening"))
        #expect(runs.selectedExecutions.map(\.status) == [.succeeded])
        runs.stop()
        await h.stop()
    }

    @Test("executionStarted on an unselected row folds its action type; on an unknown run it does nothing")
    func startedOnOtherRows() async throws {
        let h = try await support.harness()
        let runs = RunsModel(app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { UITest.t0 })
        runs.start()
        await runs.settle()
        var live = RunBuilder(flow: h.flows[0], status: .running)
        runs.handle(.runStarted(live.run, flowSlug: "evening"))
        live.add("start", status: .running)
        let started = try #require(live.executions.last)
        runs.handle(.executionStarted(started, flowSlug: "evening"))
        #expect(runs.selectedRunID == nil)
        #expect(runs.rows.first?.actionTypes.contains(started.actionType) == true)
        #expect(runs.rows.first?.triggerSlug == "start")
        var stranger = RunBuilder(flow: h.flows[0], status: .running)
        stranger.add("start", status: .running)
        try runs.handle(.executionStarted(#require(stranger.executions.last), flowSlug: "x"))
        #expect(runs.rows.count == 1)
        runs.stop()
        await h.stop()
    }

    @Test("the tick advances the clock and leaves the steps to the events")
    func tickKeepsSteps() async throws {
        let h = try await support.harness()
        var now = UITest.t0
        let runs = RunsModel(app: h.app, calendar: .fixed(), tickInterval: .seconds(3600), now: { now })
        runs.start()
        await runs.settle()
        var live = RunBuilder(flow: h.flows[0], status: .running)
        runs.handle(.runStarted(live.run, flowSlug: "evening"))
        runs.select(live.run.id)
        await runs.settle()
        live.add("start", status: .running)
        let started = try #require(live.executions.last)
        runs.handle(.executionStarted(started, flowSlug: "evening"))
        now = UITest.t0.addingTimeInterval(5)
        runs.tick()
        await runs.settle()
        #expect(runs.now == now)
        #expect(runs.rows.first?.durationMilliseconds(now: runs.now) == 5000)
        #expect(runs.selectedExecutions == [started])
        runs.stop()
        await h.stop()
    }
}
