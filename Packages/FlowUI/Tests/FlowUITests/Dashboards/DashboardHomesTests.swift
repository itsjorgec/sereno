// DashboardHomesTests — a dashboard's Home (ADR 0041 §7, D-160): the list shows the selected home's dashboards and
// the All-homes ones (tagged), nothing changes with one home, a new dashboard defaults to the selected home, the row
// menu's Home moves one, an import follows its `home_scope`, and panels bind the dashboard's home as `:home`.
// Home names are invented.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard homes (D-160)")
@MainActor
struct DashboardHomesTests {
    static let homeA = HomeID("0A000000-0000-4000-8000-00000000000A")
    static let beach = HomeID("0B000000-0000-4000-8000-00000000000B")
    static let twoHomes = [DashboardHome(id: homeA, name: "Home A"), DashboardHome(id: beach, name: "Beach House")]

    static func dashboard(_ slug: Slug, home: HomeID?) -> Dashboard {
        var dashboard = Dashboard.makeEmpty(slug: slug, name: slug.rawValue.capitalized)
        dashboard.homeID = home
        return dashboard
    }

    static let three = [
        dashboard("mine", home: homeA), dashboard("beachy", home: beach), dashboard("everywhere", home: nil),
    ]

    private func list(
        _ dashboards: [Dashboard] = three, homes: [DashboardHome] = twoHomes, selected: HomeID? = homeA
    ) async throws -> (DashboardListModel, InMemoryDashboardStore) {
        let store = InMemoryDashboardStore(dashboards: dashboards, homes: homes, selectedHome: selected)
        let defaults = try UITest.defaults()
        // Home is seeded on the first load; leave it out of these lists.
        defaults.set(true, forKey: DashboardListModel.homeSeedKey)
        let model = DashboardListModel(store: store, defaults: defaults)
        await model.load()
        return (model, store)
    }

    @Test("the list shows the selected home's dashboards and the All-homes ones, the latter tagged")
    func listPerHome() async throws {
        let (model, store) = try await list()
        #expect(model.showsHomes)
        #expect(Set(model.summaries.map(\.slug)) == ["mine", "everywhere"])
        let rows = Dictionary(uniqueKeysWithValues: model.rows.map { ($0.summary.slug, $0.tagsAllHomes) })
        #expect(rows == ["mine": false, "everywhere": true])
        #expect(model.homeTitle(nil) == "All homes")
        #expect(model.homeTitle(Self.beach) == "Beach House")

        await store.select(Self.beach)
        await model.homeSelectionChanged()
        #expect(Set(model.summaries.map(\.slug)) == ["beachy", "everywhere"])
    }

    @Test("with one home every dashboard is listed, untagged, and new ones are All homes")
    func oneHomeChangesNothing() async throws {
        let (model, _) = try await list(homes: [DashboardHome(id: Self.homeA, name: "Home A")])
        #expect(!model.showsHomes)
        #expect(Set(model.summaries.map(\.slug)) == ["mine", "beachy", "everywhere"])
        #expect(model.rows.allSatisfy { !$0.tagsAllHomes })
        #expect(model.defaultHomeForNew == nil)
    }

    @Test("a new dashboard defaults to the selected home; All homes can be chosen")
    func createDefaultsToSelectedHome() async throws {
        let (model, store) = try await list()
        #expect(model.defaultHomeForNew == Self.homeA)
        try await model.create(name: "Climate", slug: "climate", description: nil, home: model.defaultHomeForNew)
        #expect(try await store.load(slug: "climate")?.homeID == Self.homeA)
        try await model.create(name: "Both", slug: "both", description: nil, home: nil)
        #expect(try await store.load(slug: "both")?.homeID == nil)
        #expect(model.summaries.contains { $0.slug == "both" })
    }

    @Test("the row menu's Home moves a dashboard; one moved to another home leaves the list")
    func setHome() async throws {
        let (model, store) = try await list()
        try await model.setHome("everywhere", to: Self.homeA)
        #expect(try await store.load(slug: "everywhere")?.homeID == Self.homeA)
        #expect(model.rows.first { $0.summary.slug == "everywhere" }?.tagsAllHomes == false)
        try await model.setHome("mine", to: Self.beach)
        #expect(!model.summaries.contains { $0.slug == "mine" })
        #expect(try await store.load(slug: "mine")?.homeID == Self.beach)
    }

    @Test("an import binds a home-scoped dashboard to the selected home; all or no scope is All homes")
    func importFollowsScope() async throws {
        let (model, store) = try await list()
        try await model.importDashboard(Self.dashboard("scoped", home: Self.beach), replacing: false, scope: .home)
        #expect(try await store.load(slug: "scoped")?.homeID == Self.homeA)
        try await model.importDashboard(Self.dashboard("wide", home: Self.beach), replacing: false, scope: .all)
        #expect(try await store.load(slug: "wide")?.homeID == nil)
        try await model.importDashboard(Self.dashboard("old", home: nil), replacing: false, scope: nil)
        #expect(try await store.load(slug: "old")?.homeID == nil)
    }

    @Test("the import sheet's Home row: its default follows the scope, a choice wins, one home stays All homes")
    func importHomeRow() async throws {
        let (model, store) = try await list()
        #expect(model.importHome(for: .home) == Self.homeA)
        #expect(model.importHome(for: .all) == nil)
        #expect(model.importHome(for: nil) == nil)
        try await model.importDashboard(
            Self.dashboard("picked", home: nil), replacing: false, scope: .home, home: .some(Self.beach)
        )
        #expect(try await store.load(slug: "picked")?.homeID == Self.beach)
        try await model.importDashboard(
            Self.dashboard("widened", home: nil), replacing: false, scope: .home, home: .some(nil)
        )
        #expect(try await store.load(slug: "widened")?.homeID == nil)

        let (single, singleStore) = try await list(homes: [DashboardHome(id: Self.homeA, name: "Home A")])
        #expect(single.importHome(for: .home) == nil)
        try await single.importDashboard(Self.dashboard("solo", home: nil), replacing: false, scope: .home)
        #expect(try await singleStore.load(slug: "solo")?.homeID == nil)
    }

    @Test("a duplicate keeps its source's home")
    func duplicateKeepsHome() async throws {
        let (model, store) = try await list()
        let copy = try await model.duplicate("mine")
        #expect(try await store.load(slug: copy)?.homeID == Self.homeA)
    }

    // MARK: home

    @Test("parameters bind the home; All homes binds nil (SQL NULL)")
    func parametersCarryTheHome() {
        let now = Date(timeIntervalSince1970: 1_790_791_200)
        let range = DashboardTimeRange.preset(.lastHour)
        #expect(range.parameters(now: now, home: Self.beach).home == Self.beach)
        #expect(range.parameters(now: now).home == nil)
    }

    @Test("the open dashboard's panels bind its home; changing the Home re-runs them with the new one")
    func panelsBindTheHome() async throws {
        let recorder = ParameterRecorder()
        let query = TimeRangeModelTests.query(recorder)
        var dashboard = Dashboard(slug: "climate", name: "Climate", panels: [TimeRangeModelTests.panel("SELECT :home")])
        dashboard.homeID = Self.beach
        let store = InMemoryDashboardStore(dashboards: [dashboard])
        let runner = PanelRunner(query: query, signals: nil, clock: PanelTestClock(), now: { TimeRangeModelTests.t0 })
        let model = DashboardModel(
            store: store, panelQuery: query, runner: runner, autosaveDelay: nil, now: { TimeRangeModelTests.t0 }
        )
        await model.activate(slug: "climate")
        try await UITest.waitUntil("first run") { await recorder.count == 1 }
        #expect(await recorder.calls.first?.parameters.home == Self.beach)
        #expect(model.home == Self.beach)

        model.setHome(nil)
        try await UITest.waitUntil("re-ran") { await recorder.count == 2 }
        #expect(await recorder.calls.last?.parameters.home == nil)
        #expect(model.document?.canUndo == false)
        try await UITest.waitUntil("saved") { model.document?.saveCount == 1 }
        #expect(try await store.load(slug: "climate")?.homeID == nil)
        model.deactivate()
    }
}
