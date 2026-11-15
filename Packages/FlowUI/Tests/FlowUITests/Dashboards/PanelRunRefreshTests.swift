// PanelRunRefreshTests — panels over the run views re-run on `DashboardRefreshSignal.flowRuns` in the same 10 s
// window device-log panels use (ADR 0031 §6 note 2026-11-15): five finished runs in 10 s give one re-run when the
// window ends; a user-table panel is untouched; a device-log flush and a finished run in one window re-run each kind
// of panel once. All on the injected clock.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Run-finished refresh window")
@MainActor
struct PanelRunRefreshTests {
    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Rig {
        let query: PanelScriptedQuery
        let clock: PanelTestClock
        let continuation: AsyncStream<DashboardRefreshSignal>.Continuation
        let runner: PanelRunner
    }

    private static func panel(_ sql: String) -> Panel {
        Panel(
            title: sql, frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: .stat(StatOptions()), sql: sql,
            refreshSeconds: nil
        )
    }

    private func rig() async throws -> Rig {
        let query = PanelScriptedQuery()
        await query.answer("runs", with: .success(PanelScriptedQuery.result(tables: ["builtin_flow_runs", "runs"])))
        await query.answer("flows", with: .success(PanelScriptedQuery.result(tables: ["flows"])))
        await query.answer("log", with: .success(PanelScriptedQuery.result(tables: ["builtin_device_events"])))
        await query.answer("user", with: .success(PanelScriptedQuery.result(tables: ["user_humidity"])))
        let clock = PanelTestClock()
        let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
        let runner = PanelRunner(
            query: { panel, _, _ in try await query.run(panel) }, signals: stream, clock: clock, now: { Self.t0 }
        )
        let panels = ["runs", "flows", "log", "user"].map(Self.panel)
        runner.start(panels: panels)
        try await UITest.waitUntil("first runs") {
            await query.calls.count == 4 && runner.runningPanels.isEmpty
                && panels.allSatisfy { !runner.tablesRead(for: $0.id).isEmpty }
        }
        return Rig(query: query, clock: clock, continuation: continuation, runner: runner)
    }

    private func send(_ signal: DashboardRefreshSignal, _ rig: Rig, expecting received: Int) async throws {
        rig.continuation.yield(signal)
        try await UITest.waitUntil("signal \(received) consumed") { rig.runner.signalsReceived == received }
        try await UITest.waitUntil("one pending window") { rig.clock.sleeperCount == 1 }
    }

    @Test("five finished runs within 10 s give one re-run of the run panels; other panels are untouched")
    func coalescesRuns() async throws {
        let rig = try await rig()
        #expect(PanelRunner.flowRunTables == ["builtin_flow_runs", "builtin_flows", "runs", "flows"])
        for index in 1 ... 5 {
            try await send(.flowRuns, rig, expecting: index)
            if index < 5 {
                rig.clock.advance(by: .seconds(2))
            }
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("runs") == 1, "nothing before the window ends")
        rig.clock.advance(by: .seconds(2))
        try await UITest.waitUntil("the window's run") {
            let runs = await rig.query.count("runs")
            let flows = await rig.query.count("flows")
            return runs == 2 && flows == 2
        }
        try await UITest.waitUntil("the window closed") { rig.clock.sleeperCount == 0 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("runs") == 2)
        #expect(await rig.query.count("user") == 1, "a user-table panel ignores finished runs")
        #expect(await rig.query.count("log") == 1, "a device-log panel ignores finished runs")
        rig.runner.stop()
    }

    @Test("a device-log flush and a finished run in one window re-run each kind of panel once")
    func sharesTheWindow() async throws {
        let rig = try await rig()
        try await send(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)), rig, expecting: 1)
        rig.clock.advance(by: .seconds(4))
        try await send(.flowRuns, rig, expecting: 2)
        rig.clock.advance(by: .seconds(6))
        try await UITest.waitUntil("the window's run") {
            let runs = await rig.query.count("runs")
            let log = await rig.query.count("log")
            return runs == 2 && log == 2
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("runs") == 2)
        #expect(await rig.query.count("log") == 2)
        #expect(await rig.query.count("user") == 1)
        rig.runner.stop()
    }
}
