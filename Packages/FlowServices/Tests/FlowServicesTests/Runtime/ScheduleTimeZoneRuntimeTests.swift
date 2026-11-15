import FlowEngine
import FlowServices
import Foundation
import Testing

/// A scheduled Flow keeps the inspector's default time zone, "System"; the runtime must register it, not
/// report a trigger issue (the owner's 04:30 Flow never fired).
@Suite("Schedule time zone in the runtime", .timeLimit(.minutes(1)))
struct ScheduleTimeZoneRuntimeTests {
    @Test(
        "a daily_at trigger with time zone System registers with no trigger issue",
        arguments: ["System", "", "system"]
    )
    func systemZoneRegisters(zone: String) async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        try await harness.save(RuntimeHarness.flow(
            "daily",
            trigger: .schedule,
            ["mode": "daily_at", "expression": "04:30", "timezone": .string(zone)]
        ))
        let status = await harness.runtime.status
        #expect(status.triggerIssues.isEmpty)
        #expect(status.registeredTriggers == ["schedule": 1])
        await harness.runtime.stop()
    }

    @Test("an unknown time zone is still a trigger issue")
    func unknownZoneIsAnIssue() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        try await harness.save(RuntimeHarness.flow(
            "daily",
            trigger: .schedule,
            ["mode": "daily_at", "expression": "04:30", "timezone": "Nowhere/City"]
        ))
        let status = await harness.runtime.status
        #expect(status.triggerIssues.map(\.flowSlug) == ["daily"])
        #expect(status.triggerIssues.first?.message.contains("timezone") == true)
        await harness.runtime.stop()
    }
}
