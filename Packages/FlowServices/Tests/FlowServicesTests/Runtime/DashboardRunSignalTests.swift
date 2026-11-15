// DashboardRunSignalTests — `DashboardRefreshSignal.flowRuns` (ADR 0031 §6 note 2026-11-15): a finished run sends
// it on `dashboardRefreshSignals()`, a run starting does not.

import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Dashboard refresh signal for finished runs")
struct DashboardRunSignalTests {
    /// Collects the signals of one subscription.
    actor Collected {
        private(set) var signals: [DashboardRefreshSignal] = []

        func append(_ signal: DashboardRefreshSignal) {
            signals.append(signal)
        }

        var flowRuns: Int {
            signals.count(where: { $0 == .flowRuns })
        }
    }

    @Test("a finished run sends .flowRuns; its start and its steps send nothing", .timeLimit(.minutes(1)))
    func finishedRunSignals() async throws {
        let harness = try RuntimeHarness()
        let collected = Collected()
        let stream = harness.runtime.dashboardRefreshSignals()
        let reader = Task {
            for await signal in stream {
                await collected.append(signal)
            }
        }
        defer { reader.cancel() }
        try await harness.start()
        let flow = try await harness.save(RuntimeHarness.flow(
            "warm", trigger: .deviceEvent, RuntimeHarness.deviceTrigger()
        ))
        await harness.setTemperature(23, from: 21)
        _ = try await harness.finishedRun(of: flow.id)
        try await harness.waitUntil("the run-finished signal") { await collected.flowRuns >= 1 }

        // The same run's events, mapped one by one: only the finish maps to a signal.
        try await harness.waitUntil("the run's events") {
            await harness.events.events.contains {
                if case .runFinished = $0 {
                    true
                } else {
                    false
                }
            }
        }
        let mapped = await harness.events.events.map { (event: $0, signal: AppRuntime.refreshSignal(for: $0)) }
        #expect(mapped.contains {
            if case .runStarted = $0.event {
                true
            } else {
                false
            }
        })
        for (event, signal) in mapped {
            if case .runFinished = event {
                #expect(signal == .flowRuns)
            } else {
                #expect(signal == nil, "\(event.consoleLine) must not refresh dashboards")
            }
        }
        #expect(await collected.flowRuns == 1)
        await harness.runtime.stop()
    }
}
