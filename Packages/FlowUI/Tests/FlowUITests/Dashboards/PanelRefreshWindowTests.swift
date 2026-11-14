// PanelRefreshWindowTests — device-log panels re-run at most once per 10 s window (D-119 note 2026-11-14): the first
// device-log write opens the window, the panels reading the log run once when it ends, writes inside it are
// absorbed, a write after it opens a new one; a user refresh runs at once and leaves the pending window alone; a
// panel over a user table is not touched by device-log writes. All on the injected clock, no real sleeps beyond the
// short settle checks the other runner tests use.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Device-log refresh window")
@MainActor
struct PanelRefreshWindowTests {
    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private struct Rig {
        let query: PanelScriptedQuery
        let clock: PanelTestClock
        let continuation: AsyncStream<DashboardRefreshSignal>.Continuation
        let runner: PanelRunner
        let log: Panel
        let user: Panel
    }

    private static func panel(_ sql: String) -> Panel {
        Panel(
            title: sql,
            frame: GridFrame(x: 0, y: 0, width: 6, height: 4),
            options: .stat(StatOptions()),
            sql: sql,
            refreshSeconds: nil
        )
    }

    private func rig() async throws -> Rig {
        let query = PanelScriptedQuery()
        await query.answer("log", with: .success(PanelScriptedQuery.result(tables: ["builtin_device_events"])))
        await query.answer("user", with: .success(PanelScriptedQuery.result(tables: ["user_humidity"])))
        let clock = PanelTestClock()
        let (stream, continuation) = AsyncStream<DashboardRefreshSignal>.makeStream()
        let runner = PanelRunner(
            query: { panel, _, _ in try await query.run(panel) }, signals: stream, clock: clock, now: { Self.t0 }
        )
        let log = Self.panel("log")
        let user = Self.panel("user")
        runner.start(panels: [log, user])
        try await UITest.waitUntil("first runs") {
            await query.calls.count == 2 && runner.runningPanels.isEmpty && !runner.tablesRead(for: log.id).isEmpty
        }
        return Rig(query: query, clock: clock, continuation: continuation, runner: runner, log: log, user: user)
    }

    private func write(_ rig: Rig, expecting received: Int) async throws {
        rig.continuation.yield(.deviceLog(DeviceLogFlush(rows: 1, at: Self.t0)))
        try await UITest.waitUntil("write \(received) consumed") { rig.runner.signalsReceived == received }
        // The window's sleep reads the clock when it starts: wait for it before the test moves the clock.
        try await UITest.waitUntil("one pending window") { rig.clock.sleeperCount == 1 }
    }

    @Test("the window is the 10 s token")
    func token() {
        #expect(PanelRunner.signalCoalesceWindow == .seconds(10))
        #expect(PanelRunner.signalCoalesceWindow == DesignTokens.Motion.dashboardDeviceLogRefresh)
    }

    @Test("five writes within 10 s give one run when the window ends; a write at 12 s gives a second")
    func coalescesPerWindow() async throws {
        let rig = try await rig()
        for index in 1 ... 5 {
            try await write(rig, expecting: index)
            if index < 5 {
                rig.clock.advance(by: .seconds(2))
            }
        }
        // t = 8 s: nothing has re-run yet.
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("log") == 1)
        rig.clock.advance(by: .seconds(2) - .milliseconds(1))
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("log") == 1, "not before the window ends")
        rig.clock.advance(by: .milliseconds(1))
        try await UITest.waitUntil("the run at 10 s") { await rig.query.count("log") == 2 }
        try await UITest.waitUntil("the window closed") { rig.clock.sleeperCount == 0 }

        rig.clock.advance(by: .seconds(2))
        try await write(rig, expecting: 6)
        rig.clock.advance(by: .seconds(10) - .milliseconds(1))
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("log") == 2)
        rig.clock.advance(by: .milliseconds(1))
        try await UITest.waitUntil("the run at 22 s") { await rig.query.count("log") == 3 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("user") == 1, "a user-table panel ignores device-log writes")
        rig.runner.stop()
    }

    @Test("a toolbar Refresh inside the window runs at once; the pending run still happens")
    func userRefreshIsImmediate() async throws {
        let rig = try await rig()
        try await write(rig, expecting: 1)
        rig.clock.advance(by: .seconds(3))
        rig.runner.refreshAll()
        try await UITest.waitUntil("immediate refresh") {
            let log = await rig.query.count("log")
            let user = await rig.query.count("user")
            return log == 2 && user == 2 && rig.runner.runningPanels.isEmpty
        }
        #expect(rig.clock.sleeperCount == 1, "the window is not reset or cancelled")
        rig.clock.advance(by: .seconds(7))
        try await UITest.waitUntil("the window's run") { await rig.query.count("log") == 3 }
        try await Task.sleep(for: .milliseconds(30))
        #expect(await rig.query.count("user") == 2)
        rig.runner.stop()
    }
}
