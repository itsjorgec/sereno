// BackupHomesTests — backup format 5 (ADR 0041 open question 4): homes by ref and name, never a HomeKit id; restore
// maps refs by name. Names are invented.
import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Backup homes (ADR 0041 open question 4)", .timeLimit(.minutes(1)))
struct BackupHomesTests {
    static let homeA = HomeID("0A000000-0000-4000-8000-00000000000A")
    static let beach = HomeID("0B000000-0000-4000-8000-00000000000B")
    static let gone = HomeID("0C000000-0000-4000-8000-00000000000C")
    static let unused = HomeID("0D000000-0000-4000-8000-00000000000D")
    static let now = Date(timeIntervalSince1970: 1_790_000_000)

    @Test func refsFollowTheCacheOrderAndKeepOnlyPresentOrUsedHomes() {
        let records = [
            HomeRecord(id: Self.beach, name: "Beach House", updatedAt: Self.now),
            HomeRecord(id: Self.gone, name: "Cabin", removedAt: Self.now, updatedAt: Self.now),
            HomeRecord(id: Self.homeA, name: "Home A", isPrimary: true, updatedAt: Self.now),
            HomeRecord(id: Self.unused, name: "Old", removedAt: Self.now, updatedAt: Self.now),
        ]
        let result = AppRuntime.backupHomes(
            records, flowHomes: [Self.homeA, nil, Self.gone, HomeID("ffff")], dashboardHomes: [nil, Self.beach]
        )
        #expect(result.entries == [
            .init(ref: "home_1", name: "Beach House"), .init(ref: "home_2", name: "Cabin"),
            .init(ref: "home_3", name: "Home A"),
        ])
        #expect(result.flowRefs == ["home_3", nil, "home_2", nil])
        #expect(result.dashboardRefs == [nil, "home_1"])
    }

    @Test("a backup names each Flow's and dashboard's home, never an id; restore maps the names back")
    func backupRoundTrip() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        try await harness.save(Flow(slug: "tick", name: "Tick", enabled: false, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
        ], homeID: Self.beach))
        var dashboard = Dashboard.makeEmpty(slug: "beach_panels", name: "Beach panels")
        dashboard.homeID = Self.beach
        try await harness.runtime.saveDashboard(dashboard)
        let backup = try await harness.runtime.backupDocument(appVersion: "0.4.0")
        let text = try #require(String(data: BackupDocument.encode(backup), encoding: .utf8))
        #expect(!text.contains(Self.beach.rawValue) && !text.contains(Self.homeA.rawValue))
        #expect(backup.homes.map(\.name) == ["Beach House", "Home A"])
        let mapping = await harness.runtime.backupHomeMapping(for: backup)
        #expect(mapping == ["home_1": Self.beach, "home_2": Self.homeA])
        #expect(backup.flowHome(at: 0, mapping: mapping) == Self.beach)
        let index = try #require(backup.dashboards.firstIndex { $0.dashboard.slug == "beach_panels" })
        #expect(backup.dashboards[index].homeScope == .home)
        #expect(backup.dashboardHome(at: index, mapping: mapping) == Self.beach)
    }
}
