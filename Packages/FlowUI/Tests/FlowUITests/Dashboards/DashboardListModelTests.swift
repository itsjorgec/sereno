// DashboardListModelTests — the Dashboards list page (D-72) and the primary Add button's command (D-73): Home is
// seeded once, sorting, Add dashboard's slug rules and duplicate-slug error, Rename, Duplicate and Delete (also of
// the open dashboard), the route across section switches, switching dashboards, the section order and the menu.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard list model")
@MainActor
struct DashboardListModelTests {
    private func summary(_ slug: Slug, _ name: String, panels: Int, updated: TimeInterval, _ text: String?)
        -> DashboardSummary
    {
        DashboardSummary(
            slug: slug, name: name, description: text, panelCount: panels,
            updatedAt: Date(timeIntervalSince1970: updated)
        )
    }

    @Test("the first load seeds Home once; a later empty list stays empty")
    func seedsHomeOnce() async throws {
        let defaults = try UITest.defaults()
        let store = InMemoryDashboardStore()
        let list = DashboardListModel(store: store, defaults: defaults)
        #expect(list.phase == .idle)
        await list.load()
        #expect(list.phase == .loaded)
        #expect(list.summaries.map(\.slug) == [Dashboard.homeSlug])
        #expect(await store.homeCreations == 1)

        try await list.delete(Dashboard.homeSlug)
        #expect(list.summaries.isEmpty)
        await list.load()
        #expect(list.summaries.isEmpty, "Home is not recreated after the user deleted it")

        let relaunched = DashboardListModel(store: store, defaults: defaults)
        await relaunched.load()
        #expect(relaunched.summaries.isEmpty)
        #expect(await store.homeCreations == 1)
    }

    @Test("a store failure on the first load shows the failed phase")
    func loadFailure() async {
        let store = InMemoryDashboardStore()
        await store.fail(with: "no database")
        let list = DashboardListModel(store: store)
        await list.load()
        #expect(list.phase == .failed("no database"))
    }

    @Test("sorting: name ascending by default; a header click flips, another column starts ascending")
    func sorting() async {
        let store = InMemoryDashboardStore(dashboards: [
            Dashboard(slug: "zeta", name: "Zeta", description: "b", panels: Dashboard.humidityPanels()),
            Dashboard(slug: "alpha", name: "alpha"),
            Dashboard(slug: "mid", name: "Mid", description: "a"),
        ])
        let list = DashboardListModel(store: store)
        await list.load()
        #expect(list.sortedSummaries.map(\.slug) == ["alpha", "home", "mid", "zeta"])
        list.toggleSort(.name)
        #expect(list.sort == .init(column: .name, ascending: false))
        #expect(list.sortedSummaries.map(\.slug) == ["zeta", "mid", "home", "alpha"])
        list.toggleSort(.panels)
        #expect(list.sort == .init(column: .panels, ascending: true))
        #expect(list.sortedSummaries.last?.slug == "zeta")
        list.toggleSort(.description)
        #expect(list.sortedSummaries.map(\.slug).prefix(2) == ["mid", "zeta"], "empty descriptions sort last")
    }

    @Test("Last updated compares dates; ties fall back to the name")
    func updatedSort() {
        let old = summary("old", "Old", panels: 0, updated: 10, nil)
        let new = summary("new", "New", panels: 0, updated: 20, nil)
        #expect(DashboardListModel.compare(old, new, by: .updated) == .orderedAscending)
        #expect(DashboardListModel.compare(old, new, by: .panels) == .orderedSame)
    }

    @Test("Add dashboard: the slug derives from the name, is made unique, and a taken slug is refused")
    func createRules() async throws {
        let store = InMemoryDashboardStore(dashboards: [Dashboard(slug: "living_room", name: "Living room")])
        let list = DashboardListModel(store: store)
        await list.load()
        #expect(list.suggestedSlug(for: "Living room") == "living_room_2")
        #expect(list.suggestedSlug(for: "Energy & Power!") == "energy_power")
        #expect(list.suggestedSlug(for: "2nd floor") == "a_2nd_floor")
        #expect(list.suggestedSlug(for: "🌡️") == "dashboard")
        #expect(list.slugProblem("living_room") != nil)
        #expect(list.slugProblem("Bad Slug") != nil)
        #expect(list.slugProblem("energy") == nil)

        let slug = try await list.create(name: "  Energy ", slug: "energy", description: "  Plugs  ")
        #expect(slug == "energy")
        let stored = try #require(await store.dashboards["energy"])
        #expect(stored.name == "Energy")
        #expect(stored.description == "Plugs")
        #expect(stored.panels.isEmpty)
        #expect(list.summaries.contains { $0.slug == "energy" })

        await #expect(throws: DashboardRepositoryError.slugTaken("energy")) {
            try await list.create(name: "Other", slug: "energy", description: nil)
        }
        await #expect(throws: DashboardStoreError.self) {
            try await list.create(name: "   ", slug: "blank", description: nil)
        }
    }

    @Test("Rename changes the name only; the open dashboard is renamed through its document")
    func rename() async throws {
        let store = InMemoryDashboardStore(dashboards: [Dashboard(slug: "energy", name: "Energy")])
        let section = DashboardModel(store: store, autosaveDelay: nil)
        let list = DashboardListModel(store: store, section: section)
        await list.load()

        try await list.rename("energy", to: "Power")
        #expect(await store.dashboards["energy"]?.name == "Power")
        #expect(list.summaries.first { $0.slug == "energy" }?.name == "Power")

        await section.open(slug: "energy")
        try await list.rename("energy", to: "Watts")
        #expect(section.document?.dashboard.name == "Watts")
        #expect(section.document?.saveState == .saved)
        #expect(await store.dashboards["energy"]?.name == "Watts")
    }

    @Test("Duplicate saves a copy under the next free slug with new ids, after flushing the open source")
    func duplicate() async throws {
        let source = Dashboard(slug: "energy", name: "Energy", panels: Dashboard.humidityPanels())
        let store = InMemoryDashboardStore(dashboards: [source])
        let section = DashboardModel(store: store, autosaveDelay: nil)
        let list = DashboardListModel(store: store, section: section)
        await list.load()
        await section.open(slug: "energy")
        let added = try #require(section.document?.addNewPanel())

        let copySlug = try await list.duplicate("energy")
        #expect(copySlug == "energy_copy")
        let copy = try #require(await store.dashboards[copySlug])
        #expect(copy.name == "Energy copy")
        #expect(copy.id != source.id)
        #expect(copy.panels.count == source.panels.count + 1, "the unsaved panel was flushed first")
        #expect(Set(copy.panels.map(\.id)).isDisjoint(with: source.panels.map(\.id) + [added]))
        #expect(try await list.duplicate("energy") == "energy_copy_2")
    }

    @Test("Delete removes any dashboard, Home included; an open one is discarded, not saved back")
    func delete() async throws {
        let store = InMemoryDashboardStore()
        let section = DashboardModel(store: store, autosaveDelay: .seconds(60))
        let list = DashboardListModel(store: store, section: section)
        await list.load()
        await section.activate(slug: Dashboard.homeSlug)
        section.document?.addNewPanel()
        #expect(section.document?.saveState == .dirty)

        try await list.delete(Dashboard.homeSlug)
        #expect(section.document == nil)
        #expect(!section.runner.isStarted)
        #expect(list.summaries.isEmpty)
        await section.flush()
        #expect(await store.dashboards.isEmpty, "the pending edit did not write Home back")
    }

    @Test("the list reload saves the open dashboard's pending edits first")
    func loadFlushes() async {
        let store = InMemoryDashboardStore()
        let section = DashboardModel(store: store, autosaveDelay: .seconds(60))
        let list = DashboardListModel(store: store, section: section)
        await section.open(slug: Dashboard.homeSlug)
        section.document?.addNewPanel()
        await list.load()
        #expect(list.summaries.first?.panelCount == 1)
    }
}

@Suite("Dashboards section")
@MainActor
struct DashboardSectionTests {
    @Test("Dashboards sits above Flows; Flows stays the first-launch section")
    func sectionOrder() throws {
        #expect(AppSection.allCases == [.dashboards, .flows, .devices, .data, .credentials, .settings])
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        #expect(app.selectedSection == .flows)
        #expect(app.dashboardRoute == .list)
    }

    @Test("the route survives switching sections and back")
    func routePersists() throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        app.openDashboard("energy")
        #expect(app.selectedSection == .dashboards)
        app.selectedSection = .data
        app.selectedSection = .dashboards
        #expect(app.dashboardRoute == .open("energy"))
        app.showDashboardList()
        app.selectedSection = .flows
        app.selectedSection = .dashboards
        #expect(app.dashboardRoute == .list)
    }

    @Test("a fresh AppModel reopens the last open dashboard; the list clears it")
    func reopensLast() throws {
        let defaults = try UITest.defaults()
        let first = try AppModel(runtime: UITest.runtime(), defaults: defaults, autosaveDelay: nil)
        first.openDashboard("energy")
        #expect(defaults.string(forKey: "ui.dashboards.lastOpen") == "energy")
        let second = try AppModel(runtime: UITest.runtime(), defaults: defaults, autosaveDelay: nil)
        #expect(second.dashboardRoute == .open("energy"))
        second.showDashboardList()
        #expect(defaults.string(forKey: "ui.dashboards.lastOpen") == nil)
        let third = try AppModel(runtime: UITest.runtime(), defaults: defaults, autosaveDelay: nil)
        #expect(third.dashboardRoute == .list)
    }

    @Test("deleting the remembered dashboard forgets it; deleting another keeps it")
    func deleteClearsLast() async throws {
        let defaults = try UITest.defaults()
        let store = InMemoryDashboardStore(dashboards: [
            Dashboard(slug: "energy", name: "Energy"), Dashboard(slug: "other", name: "Other"),
        ])
        let list = DashboardListModel(store: store, defaults: defaults)
        defaults.set("energy", forKey: "ui.dashboards.lastOpen")
        try await list.delete("other")
        #expect(defaults.string(forKey: "ui.dashboards.lastOpen") == "energy")
        try await list.delete("energy")
        #expect(defaults.string(forKey: "ui.dashboards.lastOpen") == nil)
    }

    @Test("a remembered dashboard that no longer exists falls back to the list and is forgotten")
    func missingFallsBack() async throws {
        let defaults = try UITest.defaults()
        defaults.set("gone", forKey: "ui.dashboards.lastOpen")
        let app = try AppModel(runtime: UITest.runtime(), defaults: defaults, autosaveDelay: nil)
        #expect(app.dashboardRoute == .open("gone"))
        let model = app.dashboardModel { DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil) }
        await model.activate(slug: "gone")
        #expect(app.dashboardRoute == .list)
        #expect(defaults.string(forKey: "ui.dashboards.lastOpen") == nil)
    }

    @Test("the app's list and section models are made once and share one store")
    func appModels() throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let section = app.dashboardModel { DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil) }
        let list = app.dashboardListModel()
        #expect(app.dashboardListModel() === list)
        #expect(list.section === section)
        #expect(list.store as? InMemoryDashboardStore === section.store as? InMemoryDashboardStore)
    }

    @Test("opening a second dashboard flushes and stops the first, and drops its undo history")
    func switchDashboards() async throws {
        let store = InMemoryDashboardStore(dashboards: [Dashboard(slug: "energy", name: "Energy")])
        let model = DashboardModel(store: store, autosaveDelay: .seconds(60))
        await model.activate(slug: Dashboard.homeSlug)
        let home = try #require(model.document)
        #expect(model.runner.isStarted)
        home.addNewPanel()
        #expect(home.saveState == .dirty)

        await model.activate(slug: "energy")
        #expect(home.saveState == .saved)
        #expect(await store.dashboards[Dashboard.homeSlug]?.panels.count == 1)
        let energy = try #require(model.document)
        #expect(energy !== home)
        #expect(energy.dashboard.slug == "energy")
        #expect(!energy.canUndo)
        #expect(model.runner.isStarted, "the runner restarted on the new dashboard")

        await model.activate(slug: "energy")
        #expect(model.document === energy, "re-opening the open dashboard keeps it")
    }

    @Test("opening a missing dashboard fails; opening another one afterwards works")
    func openMissing() async {
        let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        await model.open(slug: "gone")
        #expect(model.document == nil)
        guard case .failed = model.phase else {
            Issue.record("expected a failed phase, got \(model.phase)")
            return
        }
        await model.open(slug: Dashboard.homeSlug)
        #expect(model.phase == .loaded)
    }

    @Test("Add dashboard (⌘⇧N) is enabled in the section, opens the list with the sheet; panel commands need .open")
    func menu() async throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: app))
        #expect(!relay.isEnabled(.addDashboard))
        let model = app.dashboardModel { DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil) }
        await model.load()
        app.openDashboard(Dashboard.homeSlug)
        #expect(relay.isEnabled(.addPanel))
        #expect(relay.isEnabled(.addDashboard))
        #expect(relay.perform(.addDashboard))
        #expect(app.dashboardRoute == .list)
        #expect(app.dashboardList?.sheet == .add)
        #expect(!relay.isEnabled(.addPanel))
        app.dashboardRoute = .open("energy")
        #expect(!relay.isEnabled(.refreshDashboard), "the loaded document is another dashboard")
    }

    @Test("the primary Add button reads Add <noun>")
    func addTitle() {
        #expect(PrimaryAddButton.title(noun: "dashboard") == "Add dashboard")
        #expect(PrimaryAddButton.title(noun: "panel") == "Add panel")
    }
}
