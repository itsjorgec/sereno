// HeldForRuntimeTests — a Device Event trigger with `held_for` registers through AppRuntime and its run sees
// `held_since` and `held_for_seconds` (ADR 0025 §3, notes 2026-11-16); a misused `held_for` is a trigger issue.

import FlowEngine
import FlowServices
import Foundation
import Testing

@Suite("AppRuntime held_for", .timeLimit(.minutes(1)))
struct HeldForRuntimeTests {
    typealias Harness = RuntimeHarness

    static func held(_ condition: String = "greater_than", extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        [
            "device_id": .string(Harness.climateID.rawValue), "capability": "temperature",
            "condition": .string(condition), "value": 25, "held_for": "1m",
        ].merging(extra) { $1 }
    }

    @Test("a held trigger registers, runs once after held_for, and the run sees the held fields")
    func registersAndRuns() async throws {
        let harness = try Harness()
        try await harness.start()
        var flow = Harness.flow("warm_for_a_minute", trigger: .deviceEvent, Self.held())
        flow.actions[1].config = ["template": [
            "held": "{{ trigger.held_for_seconds }}", "since": "{{ trigger.held_since }}",
        ]]
        flow = try await harness.save(flow)
        let status = await harness.runtime.status
        #expect(status.registeredTriggers == ["device_event": 1])
        #expect(status.triggerIssues.isEmpty)

        await harness.setTemperature(30, from: 21.3)
        let deadline = Harness.t0.addingTimeInterval(60)
        try await harness.waitUntil("the hold's sleeper") { await harness.clock.sleeperDeadlines.contains(deadline) }
        #expect(try await harness.runs(of: flow.id).isEmpty)
        await harness.clock.advance(to: deadline)

        let run = try await harness.finishedRun(of: flow.id)
        #expect(run.status == .succeeded)
        let repository = try #require(await harness.runtime.runRepository)
        let output = try await repository.executions(of: run.id).last?.output
        #expect(output?["held"] == 60)
        #expect(output?["since"] == "2026-09-30T12:00:00Z")
        await harness.runtime.stop()
    }

    @Test("held_for with a crossing or with debounce_ms is a trigger issue")
    func misuseIsAnIssue() async throws {
        let harness = try Harness()
        try await harness.start()
        try await harness.save(Harness.flow("crossing", trigger: .deviceEvent, Self.held("crosses_above")))
        try await harness.save(Harness.flow(
            "debounced", trigger: .deviceEvent, Self.held(extra: ["debounce_ms": 500])
        ))
        let status = await harness.runtime.status
        #expect(status.registeredTriggers.isEmpty)
        #expect(status.triggerIssues.map(\.flowSlug).sorted() == ["crossing", "debounced"])
        #expect(status.triggerIssues.allSatisfy { $0.message.hasPrefix("invalid_config: held_for") })
        await harness.runtime.stop()
    }
}
