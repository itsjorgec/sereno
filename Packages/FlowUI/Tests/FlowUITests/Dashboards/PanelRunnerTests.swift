// PanelRunnerTests — refresh rules of ADR 0031 §6: per-panel timers on an injected clock, device-log signals
// coalesced and filtered by tables read, store writes ignored in wave 1, one run per panel at a time, error and
// timeout states, and stop cancelling everything.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Panel runner")
@MainActor
struct PanelRunnerTests {
    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func panel(_ sql: String, refresh: Int? = nil, options: PanelOptions = .stat(StatOptions())) -> Panel {
        Panel(
            title: sql, frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: options, sql: sql,
            refreshSeconds: refresh
        )
    }

    private func makeRunner(
        _ query: PanelScriptedQuery,
        clock: PanelTestClock,
        signals: AsyncStream<DashboardRefreshSignal>? = nil
    ) -> PanelRunner {
        PanelRunner(
            query: { panel, _, _ in try await query.run(panel) }, signals: signals, clock: clock, now: { Self.t0 }
        )
    }

    private func isLoaded(_ state: PanelState) -> Bool {
        if case .loaded = state {
            true
        } else {
            false
        }
    }

    @Test("start runs every panel and lands in loaded with the shaped data")
    func startLoads() async throws {
        let query = PanelScriptedQuery()
        let runner = makeRunner(query, clock: PanelTestClock())
        let stat = panel("SELECT 1")
        #expect(runner.state(for: stat.id) == .idle)
        runner.start(panels: [stat])
        #expect(runner.state(for: stat.id) == .loading)
        try await UITest.waitUntil("loaded") { isLoaded(runner.state(for: stat.id)) }
        let expected = PanelData.make(PanelScriptedQuery.result(tables: []), options: stat.options)
        #expect(runner.state(for: stat.id) == .loaded(expected, updatedAt: Self.t0, isTruncated: false))
        #expect(!runner.isRunning(stat.id))
        runner.stop()
    }

    @Test("a panel refreshes on its own interval; a manual panel never schedules")
    func timerSchedule() async throws {
        let query = PanelScriptedQuery()
        let clock = PanelTestClock()
        let runner = makeRunner(query, clock: clock)
        let timed = panel("timed", refresh: 30)
        let manual = panel("manual", refresh: nil)
        runner.start(panels: [timed, manual])
        try await UITest.waitUntil("first runs and one timer") {
            await query.calls.count == 2 && clock.sleeperCount == 1
        }
        clock.advance(by: .seconds(29))
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.count("timed") == 1)
        clock.advance(by: .seconds(1))
        try await UITest.waitUntil("the 30 s tick") { await query.count("timed") == 2 }
        try await UITest.waitUntil("the timer sleeps again") { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(30))
        try await UITest.waitUntil("the 60 s tick") { await query.count("timed") == 3 }
        #expect(await query.count("manual") == 1)
        runner.stop()
    }

    @Test("an interval under the minimum is clamped to 5 s")
    func minimumInterval() async throws {
        let query = PanelScriptedQuery()
        let clock = PanelTestClock()
        let runner = makeRunner(query, clock: clock)
        runner.start(panels: [panel("fast", refresh: 1)])
        try await UITest.waitUntil("timer") { clock.sleeperCount == 1 }
        clock.advance(by: .seconds(4))
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.count("fast") == 1)
        clock.advance(by: .seconds(1))
        try await UITest.waitUntil("the 5 s tick") { await query.count("fast") == 2 }
        runner.stop()
    }

    @Test("device-log signals coalesce to one refresh after the window, only for panels reading the log")
    func signalsCoalesceAndFilter() async throws {
        let query = PanelScriptedQuery()
        await query.answer("log", with: .success(PanelScriptedQuery.result(tables: ["builtin_device_events"])))
        await query.answer("state", with: .success(PanelScriptedQuery.result(tables: ["device_state_log"])))
        await query.answer("user", with: .success(PanelScriptedQuery.result(tables: ["user_humidity"])))
        let clock = PanelTestClock()
        let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
        let runner = makeRunner(query, clock: clock, signals: stream)
        let panels = [panel("log"), panel("state"), panel("user")]
        runner.start(panels: panels)
        try await UITest.waitUntil("first runs") {
            panels.allSatisfy { isLoaded(runner.state(for: $0.id)) }
        }
        #expect(runner.tablesRead(for: panels[0].id) == ["builtin_device_events"])

        for _ in 0 ..< 5 {
            continuation.yield(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)))
        }
        try await UITest.waitUntil("the burst is consumed") { runner.signalsReceived == 5 }
        #expect(clock.sleeperCount == 1, "one pending refresh for the whole burst")
        clock.advance(by: PanelRunner.signalCoalesceWindow - .milliseconds(1))
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.calls.count == 3)
        clock.advance(by: .milliseconds(1))
        try await UITest.waitUntil("the coalesced refresh") {
            let log = await query.count("log")
            let state = await query.count("state")
            return log == 2 && state == 2
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.count("user") == 1)
        #expect(await query.calls.count == 5)
        runner.stop()
    }

    @Test("a store-write signal is a no-op in wave 1")
    func storeWriteIgnored() async throws {
        let query = PanelScriptedQuery()
        await query.answer("user", with: .success(PanelScriptedQuery.result(tables: ["user_humidity"])))
        let clock = PanelTestClock()
        let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
        let runner = makeRunner(query, clock: clock, signals: stream)
        runner.start(panels: [panel("user")])
        try await UITest.waitUntil("first run") { await query.calls.count == 1 }
        continuation.yield(.storeWrite(table: "user_humidity"))
        try await UITest.waitUntil("signal consumed") { runner.signalsReceived == 1 }
        #expect(clock.sleeperCount == 0)
        #expect(await query.calls.count == 1)
        runner.stop()
    }

    @Test("never two runs of one panel: refreshes during a run collapse into one run after it")
    func noConcurrentRuns() async throws {
        let query = PanelScriptedQuery()
        await query.hold()
        let runner = makeRunner(query, clock: PanelTestClock())
        let one = panel("one")
        runner.start(panels: [one])
        try await UITest.waitUntil("first run in flight") { await query.inFlight == 1 }
        #expect(runner.isRunning(one.id))
        runner.refresh(one.id)
        runner.refresh(one.id)
        runner.refreshAll()
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.calls.count == 1)
        await query.release()
        try await UITest.waitUntil("the one queued run") { await query.calls.count == 2 }
        await query.release()
        try await UITest.waitUntil("idle") { !runner.isRunning(one.id) }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await query.calls.count == 2)
        #expect(await query.maxInFlight == 1)
        runner.stop()
    }

    @Test("a changed SQL re-runs at once; an in-flight run of the old SQL is discarded")
    func sqlChangeReruns() async throws {
        let query = PanelScriptedQuery()
        let runner = makeRunner(query, clock: PanelTestClock())
        var edited = panel("old")
        runner.start(panels: [edited])
        try await UITest.waitUntil("first run") { isLoaded(runner.state(for: edited.id)) }

        await query.hold()
        runner.refresh(edited.id)
        try await UITest.waitUntil("old run in flight") { await query.inFlight == 1 }
        edited.sql = "new"
        await query.answer("new", with: .failure(QueryError(kind: .sqlite, message: "boom", offset: 2)))
        runner.update(panels: [edited])
        await query.release()
        try await UITest.waitUntil("the new SQL ran") { await query.count("new") == 1 }
        await query.release()
        try await UITest.waitUntil("its outcome shows") {
            runner.state(for: edited.id) == .failed(message: "boom", offset: 2)
        }
        #expect(await query.maxInFlight == 1)
        runner.stop()
    }

    @Test("changed options reshape the cached result without a query")
    func optionsReshape() async throws {
        let query = PanelScriptedQuery()
        let runner = makeRunner(query, clock: PanelTestClock())
        var edited = panel("SELECT 1")
        runner.start(panels: [edited])
        try await UITest.waitUntil("loaded") { isLoaded(runner.state(for: edited.id)) }
        edited.options = .table
        runner.update(panels: [edited])
        guard case let .loaded(data, _, _) = runner.state(for: edited.id) else {
            Issue.record("not loaded")
            return
        }
        #expect(data.content == .table(PanelData.Table(
            columns: [QueryResult.Column(name: "v", type: .number)], rows: [[1]]
        )))
        #expect(await query.calls.count == 1)
        runner.update(panels: [])
        #expect(runner.state(for: edited.id) == .idle, "a removed panel is forgotten")
        runner.stop()
    }

    @Test("SQL errors keep their offset; a deadline shows as timed out; other errors as text")
    func errorStates() async throws {
        let query = PanelScriptedQuery()
        await query.answer("bad", with: .failure(QueryError(kind: .notReadOnly, message: "read only", offset: nil)))
        await query.answer("slow", with: .failure(QueryError(kind: .timedOut(.seconds(2)), message: "slow")))
        await query.answer("syntax", with: .failure(QueryError(kind: .sqlite, message: "near x", offset: 7)))
        let runner = makeRunner(query, clock: PanelTestClock())
        let panels = [panel("bad"), panel("slow"), panel("syntax")]
        runner.start(panels: panels)
        try await UITest.waitUntil("all failed") { await query.calls.count == 3 && runner.runningPanels.isEmpty }
        #expect(runner.state(for: panels[0].id) == .failed(message: "read only", offset: nil))
        #expect(runner.state(for: panels[1].id) == .timedOut(.seconds(2)))
        #expect(runner.state(for: panels[2].id) == .failed(message: "near x", offset: 7))
        #expect(PanelRunner.state(for: AppRuntimeError.notRunning) == .failed(
            message: String(describing: AppRuntimeError.notRunning), offset: nil
        ))
        runner.stop()
    }

    @Test("stop cancels timers, the signal subscription and runs in flight; nothing runs afterwards")
    func stopCancels() async throws {
        let query = PanelScriptedQuery()
        await query.answer("log", with: .success(PanelScriptedQuery.result(tables: ["builtin_device_events"])))
        let clock = PanelTestClock()
        let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
        let runner = makeRunner(query, clock: clock, signals: stream)
        let log = panel("log", refresh: 30)
        runner.start(panels: [log])
        try await UITest.waitUntil("loaded with a timer") {
            isLoaded(runner.state(for: log.id)) && clock.sleeperCount == 1
        }
        continuation.yield(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)))
        try await UITest.waitUntil("coalescing pending") { clock.sleeperCount == 2 }
        await query.hold()
        runner.refresh(log.id)
        try await UITest.waitUntil("a run in flight") { await query.inFlight == 1 }

        runner.stop()
        try await UITest.waitUntil("sleepers cancelled") { clock.sleeperCount == 0 }
        clock.advance(by: .seconds(120))
        continuation.yield(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)))
        await query.release()
        try await UITest.waitUntil("the cancelled run returned") { !runner.isRunning(log.id) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await query.calls.count == 2)
        #expect(isLoaded(runner.state(for: log.id)), "the cached result stays for the next start")
        #expect(!runner.isStarted)
    }

    @Test("a first run cancelled by stop goes back to idle, not loading")
    func stopDuringFirstRun() async throws {
        let query = PanelScriptedQuery()
        await query.hold()
        let runner = makeRunner(query, clock: PanelTestClock())
        let one = panel("one")
        runner.start(panels: [one])
        try await UITest.waitUntil("in flight") { await query.inFlight == 1 }
        runner.stop()
        await query.release()
        try await UITest.waitUntil("returned") { !runner.isRunning(one.id) }
        #expect(runner.state(for: one.id) == .idle)
    }

    @Test("a runner built from a signal factory subscribes again after a restart")
    func factoryRestart() async throws {
        let query = PanelScriptedQuery()
        await query.answer("log", with: .success(PanelScriptedQuery.result(tables: ["builtin_device_events"])))
        let clock = PanelTestClock()
        var continuations: [AsyncStream<DashboardRefreshSignal>.Continuation] = []
        let runner = PanelRunner(
            query: { panel, _, _ in try await query.run(panel) },
            makeSignals: {
                let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
                continuations.append(continuation)
                return stream
            },
            clock: clock, now: { Self.t0 }
        )
        let log = panel("log")
        runner.start(panels: [log])
        runner.stop()
        runner.start(panels: [log])
        #expect(continuations.count == 2)
        try await UITest.waitUntil("loaded") { isLoaded(runner.state(for: log.id)) && !runner.isRunning(log.id) }
        let before = await query.calls.count
        continuations[1].yield(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)))
        try await UITest.waitUntil("pending") { clock.sleeperCount == 1 }
        clock.advance(by: PanelRunner.signalCoalesceWindow)
        try await UITest.waitUntil("refreshed") { await query.calls.count == before + 1 }
        runner.stop()
    }
}
