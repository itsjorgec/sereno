// DashboardModelTests — the open-dashboard model (D-63, D-72): Home is created once, the humidity shortcut follows its
// two inputs, the toolbar commands, `AppModel.dashboards` keeping the model, the runtime store, and the View menu
// bindings.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard model")
@MainActor
struct DashboardModelTests {
    @Test("load creates Home once, even across repeated, concurrent and second-model loads")
    func createsHomeOnce() async throws {
        let store = InMemoryDashboardStore()
        let model = DashboardModel(store: store, autosaveDelay: nil)
        #expect(model.phase == .idle)
        async let first: Void = model.load()
        async let second: Void = model.load()
        _ = await (first, second)
        let document = try #require(model.document)
        #expect(model.phase == .loaded)
        #expect(document.dashboard.slug == Dashboard.homeSlug)
        #expect(document.dashboard.name == "Home")
        await model.load()
        #expect(model.document === document)
        #expect(await store.homeCreations == 1)

        let other = DashboardModel(store: store, autosaveDelay: nil)
        await other.load()
        #expect(other.document?.dashboard.id == document.dashboard.id)
        #expect(await store.homeCreations == 1)
    }

    @Test("an existing Home is opened, not recreated")
    func opensExisting() async {
        let home = Dashboard(slug: Dashboard.homeSlug, name: "Home", panels: Dashboard.humidityPanels())
        let store = InMemoryDashboardStore(dashboards: [home])
        let model = DashboardModel(store: store, autosaveDelay: nil)
        await model.load()
        #expect(model.document?.dashboard == home)
        #expect(await store.homeCreations == 0)
    }

    @Test("a store failure shows the failed phase and no document")
    func failure() async {
        let store = InMemoryDashboardStore()
        await store.fail(with: "no database")
        let model = DashboardModel(store: store, autosaveDelay: nil)
        await model.load()
        #expect(model.phase == .failed("no database"))
        #expect(model.document == nil)
        model.requestAddPanel()
        #expect(model.panelEditor == nil)
    }

    @Test("the runtime store waits for the runtime, creates Home once and persists saves")
    func runtimeStore() async throws {
        let runtime = UITest.runtime()
        let store = RuntimeDashboardStore(runtime: runtime)
        let early = Task { try await store.ensureHome() }
        await runtime.start()
        let home = try await early.value
        #expect(home.slug == Dashboard.homeSlug)
        #expect(try await store.ensureHome().id == home.id)

        let model = DashboardModel(store: store, autosaveDelay: nil)
        await model.load()
        let document = try #require(model.document)
        #expect(document.dashboard.id == home.id)
        let id = document.addNewPanel()
        await document.save()
        #expect(document.saveState == .saved)
        let stored = try #require(try await runtime.loadDashboard(slug: Dashboard.homeSlug))
        #expect(stored.panel(id)?.title == "Untitled panel")
    }

    @Test("the panel editor's schema gives each built-in view its own row count")
    func schemaRowCounts() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        try await runtime.createFlow(name: "Porch lights")
        let schema = await DashboardModel.schema(runtime: runtime)
        let counts = Dictionary(uniqueKeysWithValues: schema.map { ($0.name, $0.rowCount) })
        #expect(counts[BuiltInTable.deviceEvents] == 0)
        #expect(counts[BuiltInTable.flowRuns] == 0)
        #expect(counts[BuiltInTable.flows] == 1, "the Flows view counts Flows, not device events")
        #expect(schema.first { $0.name == BuiltInTable.flows }?.columns.isEmpty == false)
        await runtime.stop()
    }

    @Test("Add humidity panels: the user table first, else the device log, else hidden")
    func humidityAvailability() async throws {
        let table = DashboardModel(
            store: InMemoryDashboardStore(), hasHumidityTable: { true }, hasHumidityEvents: { true },
            autosaveDelay: nil
        )
        await table.load()
        #expect(table.humiditySource == .userTable)
        #expect(table.canAddHumidityPanels)
        table.addHumidityPanels()
        let panels = try #require(table.document?.dashboard.panels)
        #expect(panels.count == 3)
        #expect(panels.allSatisfy { $0.sql.contains("user_humidity") })
        #expect(table.document?.undoStack.undoCount == 1)

        let events = DashboardModel(
            store: InMemoryDashboardStore(), hasHumidityTable: { false }, hasHumidityEvents: { true },
            autosaveDelay: nil
        )
        await events.load()
        #expect(events.humiditySource == .deviceLog)
        events.addHumidityPanels()
        #expect(events.document?.dashboard.panels.allSatisfy { $0.sql.contains("builtin_device_events") } == true)

        let none = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        await none.load()
        #expect(none.humiditySource == nil)
        #expect(!none.canAddHumidityPanels)
        none.addHumidityPanels()
        #expect(none.document?.dashboard.panels.isEmpty == true)
    }

    @Test("humidity availability is re-checked on each load")
    func humidityRecheck() async {
        let flag = Flag()
        let model = DashboardModel(
            store: InMemoryDashboardStore(), hasHumidityTable: { await flag.value }, autosaveDelay: nil
        )
        await model.load()
        #expect(!model.canAddHumidityPanels)
        await flag.set(true)
        await model.load()
        #expect(model.canAddHumidityPanels)
    }

    @Test("Add panel… opens the editor on a new panel, Edit… on a known one; Refresh bumps the generation")
    func commands() async throws {
        let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        await model.load()
        model.requestAddPanel()
        #expect(model.panelEditor == .new)
        let id = try #require(model.document?.addNewPanel())
        model.requestEdit(id)
        #expect(model.panelEditor == .edit(id))
        model.panelEditor = nil
        model.requestEdit(UUID())
        #expect(model.panelEditor == nil)
        model.refresh()
        model.refresh()
        #expect(model.refreshGeneration == 2)
    }

    @Test("AppModel makes the dashboards model once and keeps it")
    func appKeepsModel() throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        #expect(app.dashboards == nil)
        var made = 0
        let make = {
            made += 1
            return DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        }
        let first = app.dashboardModel(make: make)
        #expect(app.dashboardModel(make: make) === first)
        #expect(app.dashboards === first)
        #expect(made == 1)
    }

    @Test("Dashboards commands: ⌘5 always switches; the rest need the section and a loaded dashboard")
    func menuBindings() async throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: app))
        #expect(relay.isEnabled(.dashboardsSection))
        for command in [MenuCommand.addPanel, .refreshDashboard] {
            #expect(!relay.isEnabled(command))
        }
        #expect(relay.perform(.dashboardsSection))
        #expect(app.selectedSection == .dashboards)
        #expect(!relay.isEnabled(.addPanel), "no dashboard loaded yet")

        let model = app.dashboardModel { DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil) }
        await model.load()
        #expect(!relay.isEnabled(.addPanel), "the list page is showing")
        app.openDashboard(Dashboard.homeSlug)
        #expect(relay.perform(.addPanel))
        #expect(model.panelEditor == .new)
        #expect(relay.perform(.refreshDashboard))
        #expect(model.refreshGeneration == 1)

        app.selectedSection = .data
        #expect(!relay.isEnabled(.refreshDashboard))
    }

    @Test("No layout mode (D-125): no shell binding answers ⌘⌥E")
    func noEditLayoutBinding() throws {
        let app = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let bound = ShellMenuBindings.make(model: app).keys
        #expect(!bound.contains { $0.shortcut?.display == "⌘⌥E" })
    }
}

/// A Bool the humidity probe reads across actors.
private actor Flag {
    var value = false

    func set(_ value: Bool) {
        self.value = value
    }
}
