import FlowEngine
@testable import FlowStore
import Testing

@Suite("Settings keys")
struct SettingsKeysTests {
    @Test("defaults apply when keys are absent or unusable (PRD §9.1, ADR 0023 §4)")
    func defaults() async throws {
        let database = try AppDatabase.inMemory()
        #expect(try await database.maxConcurrentRuns() == 8)
        #expect(try await database.retentionDays() == 30)
        #expect(try await database.retentionMaxBytes() == 524_288_000)
        #expect(try await database.location() == nil)
        try await database.setSetting(SettingsKey.maxConcurrentRuns, to: 0)
        try await database.setSetting(SettingsKey.retentionDays, to: "ten")
        #expect(try await database.maxConcurrentRuns() == 8)
        #expect(try await database.retentionDays() == 30)
    }

    @Test("stored values are read back typed")
    func storedValues() async throws {
        let database = try AppDatabase.inMemory()
        try await database.setSetting(SettingsKey.maxConcurrentRuns, to: 4)
        try await database.setSetting(SettingsKey.retentionMaxBytes, to: 1_000_000)
        #expect(try await database.maxConcurrentRuns() == 4)
        #expect(try await database.retentionMaxBytes() == 1_000_000)
        #expect(SettingsKey.maxConcurrentRuns == "runner.max_concurrent_runs")
    }

    @Test("the Automation health seed flag (D-124) is absent until written, then reads back true")
    func automationHealthSeeded() async throws {
        let database = try AppDatabase.inMemory()
        #expect(SettingsKey.automationHealthSeeded == "dashboards.seeded.automation_health")
        #expect(try await database.setting(SettingsKey.automationHealthSeeded) == nil)
        try await database.setSetting(SettingsKey.automationHealthSeeded, to: .bool(true))
        #expect(try await database.setting(SettingsKey.automationHealthSeeded)?.boolValue == true)
    }

    @Test("location needs both coordinates, in range (ADR 0024)")
    func location() async throws {
        let database = try AppDatabase.inMemory()
        try await database.setSetting(SettingsKey.latitude, to: 41.93)
        #expect(try await database.location() == nil, "longitude missing")
        try await database.setLocation(latitude: 41.93, longitude: -87.65)
        let location = try #require(try await database.location())
        #expect(location.latitude == 41.93)
        #expect(location.longitude == -87.65)
        try await database.setSetting(SettingsKey.latitude, to: 91)
        #expect(try await database.location() == nil, "latitude out of range")
    }
}
