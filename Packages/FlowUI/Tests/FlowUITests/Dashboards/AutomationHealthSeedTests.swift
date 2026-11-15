// AutomationHealthSeedTests — the "Automation health" dashboard ships with the app, seeded once per database as an
// ordinary dashboard beside Home (D-124): the first seed saves it, a second does not, a deleted or renamed one is never
// recreated, an existing slug is never overwritten; the runtime store keeps the flag in `settings`; the seeded document
// passes FlowFormat's validator; and its panels read the run views, so a finished run refreshes them.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Automation health seed (D-124)")
@MainActor
struct AutomationHealthSeedTests {
    @Test("the store seeds once: a second call, a deleted copy and a taken slug never save it again")
    func inMemoryStore() async throws {
        let store = InMemoryDashboardStore(automationHealthSeeded: false)
        #expect(try await store.seedAutomationHealth())
        let seeded = try #require(await store.dashboards[Dashboard.automationHealthSlug])
        #expect(seeded.name == "Automation health")
        #expect(seeded.panels.count == 5)
        #expect(try await !store.seedAutomationHealth(), "the second call does nothing")
        try await store.delete(slug: Dashboard.automationHealthSlug)
        #expect(try await !store.seedAutomationHealth())
        #expect(await store.dashboards[Dashboard.automationHealthSlug] == nil, "a deleted one stays deleted")

        let mine = Dashboard(slug: Dashboard.automationHealthSlug, name: "Mine")
        let taken = InMemoryDashboardStore(dashboards: [mine], automationHealthSeeded: false)
        #expect(try await !taken.seedAutomationHealth())
        #expect(await taken.dashboards[Dashboard.automationHealthSlug] == mine, "an existing slug is kept")
        #expect(await taken.automationHealthSeeded)
    }

    @Test("the list shows Home and Automation health on a fresh database; deleting it does not bring it back")
    func listModel() async throws {
        let store = InMemoryDashboardStore(automationHealthSeeded: false)
        let defaults = try UITest.defaults()
        let list = DashboardListModel(store: store, defaults: defaults)
        await list.load()
        #expect(list.summaries.map(\.slug) == [Dashboard.automationHealthSlug, Dashboard.homeSlug])
        #expect(list.summaries.first?.panelCount == 5)
        try await list.rename(Dashboard.automationHealthSlug, to: "Runs")
        try await list.delete(Dashboard.automationHealthSlug)
        let next = DashboardListModel(store: store, defaults: defaults)
        await next.load()
        #expect(next.summaries.map(\.slug) == [Dashboard.homeSlug])
    }

    @Test("a failed seed does not block the list, and the next load asks again")
    func failedSeed() async {
        let store = FailingSeedStore()
        let list = DashboardListModel(store: store)
        await list.load()
        #expect(list.phase == .loaded)
        await list.load()
        #expect(await store.seedCalls == 2)
    }

    @Test("the runtime store keeps the flag in settings: seeded once, never recreated after a delete")
    func runtimeStore() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let store = RuntimeDashboardStore(runtime: runtime)
        #expect(try await runtime.setting(SettingsKey.automationHealthSeeded) == nil)
        #expect(try await store.seedAutomationHealth())
        #expect(try await runtime.setting(SettingsKey.automationHealthSeeded) == .bool(true))
        let stored = try #require(try await runtime.loadDashboard(slug: Dashboard.automationHealthSlug))
        #expect(stored.timeRange == .object(["preset": .string("7d")]))
        #expect(DashboardTimeRange.resolved(stored.timeRange) == .preset(.last7Days))
        #expect(try await !store.seedAutomationHealth())
        #expect(try await runtime.deleteDashboard(slug: Dashboard.automationHealthSlug))
        #expect(try await !store.seedAutomationHealth())
        #expect(try await runtime.loadDashboard(slug: Dashboard.automationHealthSlug) == nil)
        await runtime.stop()
    }

    @Test("an existing database with a dashboard under the slug keeps it and only records the flag")
    func runtimeStoreKeepsExisting() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let mine = Dashboard(slug: Dashboard.automationHealthSlug, name: "Mine")
        try await runtime.saveDashboard(mine)
        let store = RuntimeDashboardStore(runtime: runtime)
        #expect(try await !store.seedAutomationHealth())
        #expect(try await runtime.loadDashboard(slug: Dashboard.automationHealthSlug)?.name == "Mine")
        #expect(try await runtime.setting(SettingsKey.automationHealthSeeded) == .bool(true))
        await runtime.stop()
    }

    @Test("the seeded dashboard is a valid sereno.dashboard document")
    func validates() throws {
        // FlowUI has its own `DashboardDocument` (the editor), so the envelope is written out here.
        let dashboard = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Dashboard.automationHealth()))
        let envelope: [String: Any] = [
            "format": "sereno.dashboard", "format_version": 1, "exported_at": "2026-11-15T00:00:00Z",
            "app_version": "test", "dashboard": dashboard,
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        let validation = DashboardValidator.validate(data: data)
        #expect(validation.document?.dashboard.slug == Dashboard.automationHealthSlug)
        #expect(validation.document?.dashboard.panels.count == 5)
        #expect(validation.isValid, "\(validation.errors)")
        #expect(validation.warnings.isEmpty, "\(validation.warnings)")
    }

    @Test("every panel runs on the run views alone, so a finished run (.flowRuns) refreshes it")
    func panelsReadTheRunViews() async throws {
        let database = try AppDatabase.inMemory()
        try await BuiltInRunViewsTests.seedRuns(database)
        let parameters = DashboardTimeRange.preset(.last7Days)
            .parameters(now: Date(timeIntervalSince1970: 1_800_000_000))
        for panel in Dashboard.automationHealth().panels {
            let result = try await database.userTables.query(
                sql: panel.sql, parameters: parameters, deadline: Dashboard.panelDeadline
            )
            #expect(!result.tablesRead.isEmpty, "\(panel.title)")
            #expect(
                result.tablesRead.isSubset(of: PanelRunner.flowRunTables.union(["action_executions", "actions"])),
                "\(panel.title) reads \(result.tablesRead)"
            )
            #expect(!result.tablesRead.isDisjoint(with: PanelRunner.flowRunTables), "\(panel.title)")
        }
    }
}

/// A store whose seed always fails; everything else is empty.
private actor FailingSeedStore: DashboardStore {
    private(set) var seedCalls = 0

    func ensureHome() async throws -> Dashboard {
        Dashboard.makeHome()
    }

    func seedAutomationHealth() async throws -> Bool {
        seedCalls += 1
        throw DashboardStoreError("no settings")
    }

    func list() async throws -> [DashboardSummary] {
        []
    }

    func load(slug _: Slug) async throws -> Dashboard? {
        nil
    }

    func save(_: Dashboard) async throws {}

    func delete(slug _: Slug) async throws {}
}
