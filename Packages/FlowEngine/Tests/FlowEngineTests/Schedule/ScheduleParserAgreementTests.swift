@testable import FlowEngine
import Foundation
import Testing

/// `ScheduleConfig` (inspector, `Flow.validate()`) and `ScheduleSpec` (the scheduler) read the same raw config
/// and must accept and refuse the same time zones, intervals and offsets (ADR 0024).
@Suite("Schedule parsers agree")
struct ScheduleParserAgreementTests {
    private static let base: [String: JSONValue] = ["mode": "daily_at", "expression": "04:30"]

    private func merged(_ extra: [String: JSONValue]) -> [String: JSONValue] {
        Self.base.merging(extra) { $1 }
    }

    private func specAccepts(_ config: [String: JSONValue]) -> Bool {
        (try? ScheduleSpec.parse(config, hasLocation: true)) != nil
    }

    private func configAccepts(_ config: [String: JSONValue]) -> Bool {
        ScheduleConfig.issues(in: config).isEmpty
    }

    @Test("Time zone spellings: both parsers accept or refuse the same", arguments: [
        ("System", true), ("system", true), (" SYSTEM ", true), ("", true), (" ", true),
        ("America/Chicago", true), ("Nowhere/City", false),
    ])
    func timeZone(text: String, valid: Bool) {
        let config = merged(["timezone": .string(text)])
        #expect(specAccepts(config) == valid, "spec \(text)")
        #expect(configAccepts(config) == valid, "config \(text)")
    }

    @Test("A missing or null time zone is the system zone in both")
    func nilTimeZone() throws {
        #expect(specAccepts(Self.base) && configAccepts(Self.base))
        #expect(specAccepts(merged(["timezone": .null])))
        #expect(try ScheduleSpec.parse(Self.base, hasLocation: true).timeZone == .current)
        #expect(ScheduleConfig(config: Self.base)?.timeZone == .current)
    }

    @Test("System spellings resolve to the same zone in both parsers", arguments: ["System", "system", "", " "])
    func sameZone(text: String) throws {
        let config = merged(["timezone": .string(text)])
        #expect(try ScheduleSpec.parse(config, hasLocation: true).timeZone == .current)
        #expect(ScheduleConfig(config: config)?.timeZone == .current)
    }

    @Test("A named zone resolves identically in both parsers")
    func namedZone() throws {
        let config = merged(["timezone": " America/Chicago "])
        #expect(try ScheduleSpec.parse(config, hasLocation: true).timeZone.identifier == "America/Chicago")
        #expect(ScheduleConfig(config: config)?.timeZone.identifier == "America/Chicago")
    }

    @Test("Interval length: both refuse under 5 s and over 366 days", arguments: [
        ("4s", false), ("5s", true), ("366d", true), ("367d", false),
    ])
    func intervalBounds(text: String, valid: Bool) {
        let config: [String: JSONValue] = ["mode": "interval", "expression": .string(text)]
        #expect(specAccepts(config) == valid, "spec \(text)")
        #expect(configAccepts(config) == valid, "config \(text)")
    }

    @Test("Solar offset: both refuse beyond a day either side", arguments: [
        (0.0, true), (1440, true), (-1440, true), (1441, false), (-1441, false),
    ])
    func offsetBounds(minutes: Double, valid: Bool) {
        let config: [String: JSONValue] = ["mode": "sunrise", "offset_minutes": .number(minutes)]
        #expect(specAccepts(config) == valid, "spec \(minutes)")
        #expect(configAccepts(config) == valid, "config \(minutes)")
    }

    @Test("A daily_at schedule with the default time zone registers and computes in the Mac's zone")
    func systemZoneRegisters() async throws {
        let harness = SchedulerTests.Harness(now: "2026-09-30T00:00:00Z")
        let id = try await harness.register(["mode": "daily_at", "expression": "04:30", "timezone": "System"])
        let next = try #require(await harness.scheduler.nextOccurrence(for: id))
        let parts = Calendar(identifier: .gregorian).dateComponents(in: .current, from: next)
        #expect(parts.hour == 4)
        #expect(parts.minute == 30)
        #expect(next > ScheduleFixture.date("2026-09-30T00:00:00Z"))
    }
}
