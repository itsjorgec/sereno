// AppRuntimeStatusItemRunTests — the status item's "Run Flow ▸" runs only Flows that are enabled now (D-41;
// security review 2026-11-15).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime status item run", .timeLimit(.minutes(1)))
struct AppRuntimeStatusItemRunTests {
    typealias Harness = RuntimeHarness

    @Test("runEnabledFlow runs an enabled Flow from its first trigger")
    func runsEnabled() async throws {
        let harness = try Harness()
        try await harness.start()
        let flow = try await harness.save(Harness.flow("on", trigger: .deviceEvent, Harness.deviceTrigger()))
        let runID = try await harness.runtime.runEnabledFlow(flowID: flow.id)
        let run = try await harness.finishedRun(of: flow.id)
        #expect(run.id == runID)
        #expect(run.status == .succeeded)
        await harness.runtime.stop()
    }

    @Test("runEnabledFlow refuses a disabled Flow and starts no run; the toolbar's runFlow still runs it")
    func refusesDisabled() async throws {
        let harness = try Harness()
        try await harness.start()
        var flow = Harness.flow("off", trigger: .deviceEvent, Harness.deviceTrigger())
        flow.enabled = false
        let saved = try await harness.save(flow)
        await #expect(throws: AppRuntimeUIError.flowDisabled(saved.id)) {
            _ = try await harness.runtime.runEnabledFlow(flowID: saved.id)
        }
        #expect(try await harness.runs(of: saved.id).isEmpty)
        // A Flow turned off after the menu was built is refused too.
        let enabled = try await harness.save(Harness.flow("later", trigger: .deviceEvent, Harness.deviceTrigger()))
        try await harness.runtime.setEnabled(flowID: enabled.id, enabled: false)
        await #expect(throws: AppRuntimeUIError.flowDisabled(enabled.id)) {
            _ = try await harness.runtime.runEnabledFlow(flowID: enabled.id)
        }
        #expect(try await harness.runs(of: enabled.id).isEmpty)
        // The editor's Run is unchanged (DESIGN §9): it runs a disabled Flow.
        _ = try await harness.runtime.runFlow(flowID: saved.id)
        #expect(try await harness.finishedRun(of: saved.id).status == .succeeded)
        await harness.runtime.stop()
    }

    @Test("runEnabledFlow reports a missing Flow and a stopped runtime")
    func errors() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) {
            _ = try await harness.runtime.runEnabledFlow(flowID: FlowID())
        }
        try await harness.start()
        let missing = FlowID()
        await #expect(throws: AppRuntimeError.flowNotFound(missing)) {
            _ = try await harness.runtime.runEnabledFlow(flowID: missing)
        }
        await harness.runtime.stop()
    }
}
