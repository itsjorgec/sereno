// DashboardIntegrationTests — wave 1 joined (task 8.12): the section model, document, runner and editor model on
// an in-memory runtime. Humidity panels over the device log run to a loaded state, an SQL edit through the editor
// path re-runs, Duplicate and Delete are one undo entry each, and undo brings panels (and their runs) back.

import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard integration")
@MainActor
struct DashboardIntegrationTests {
    private func isLoaded(_ state: PanelState) -> Bool {
        if case .loaded = state {
            true
        } else {
            false
        }
    }

    private func statValue(_ state: PanelState) -> Double? {
        if case let .loaded(data, _, _) = state, case let .stat(stat) = data.content {
            stat.value
        } else {
            nil
        }
    }

    private func model(runtime: AppRuntime) -> DashboardModel {
        DashboardModel(
            store: RuntimeDashboardStore(runtime: runtime),
            hasHumidityEvents: { true },
            panelQuery: { try await PanelRunner.runPanel($0, $1, deadline: $2, runtime: runtime) },
            runner: PanelRunner(runtime: runtime),
            autosaveDelay: nil
        )
    }

    @Test("humidity panels run on the runtime; edit, duplicate, delete and undo keep the runner in step")
    func endToEnd() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let model = model(runtime: runtime)
        await model.activate()
        let document = try #require(model.document)
        #expect(model.runner.isStarted)
        #expect(model.humiditySource == .deviceLog)

        model.addHumidityPanels()
        let panels = document.dashboard.panels
        #expect(panels.count == 3)
        #expect(panels.allSatisfy { $0.sql.contains("builtin_device_events") })
        try await UITest.waitUntil("three humidity panels loaded") {
            panels.allSatisfy { isLoaded(model.runner.state(for: $0.id)) }
        }
        for panel in panels.dropFirst() {
            guard case let .loaded(data, _, _) = model.runner.state(for: panel.id) else { continue }
            #expect(data.content == .problem(.noRows), "an empty device log has no \(panel.visualization) rows")
        }

        // Edit the stat panel's SQL through the editor model, as the sheet does.
        let statID = panels[0].id
        model.requestEdit(statID)
        let request = try #require(model.panelEditor)
        let draft = try PanelEditorModel(
            panel: #require(model.editorPanel(for: request)), columns: document.columns, preview: model.previewQuery
        )
        draft.sql = "SELECT 42 AS humidity"
        await draft.runPreview()
        #expect(draft.previewState.result?.rows == [[42]])
        #expect(draft.canSave)
        model.savePanel(draft.panel, for: request)
        #expect(model.panelEditor == nil)
        #expect(document.dashboard.panel(statID)?.sql == "SELECT 42 AS humidity")
        try await UITest.waitUntil("the edited panel re-ran") {
            statValue(model.runner.state(for: statID)) == 42
        }

        // Duplicate: a copy below, selected, run by the runner.
        let undoBefore = document.undoStack.undoCount
        model.duplicatePanel(statID)
        #expect(document.dashboard.panels.count == 4)
        let copy = try #require(document.selectedPanel)
        #expect(copy.id != statID)
        #expect(copy.title == "Average humidity copy")
        #expect(copy.sql == "SELECT 42 AS humidity")
        #expect(copy.frame.width == panels[0].frame.width && copy.frame.height == panels[0].frame.height)
        #expect(GridLayout.isValid(document.dashboard.panels, columns: document.columns))
        #expect(document.undoStack.undoCount == undoBefore + 1)
        try await UITest.waitUntil("the copy ran") { isLoaded(model.runner.state(for: copy.id)) }

        // Delete (the grid's confirmed path ends in deletePanel), then undo restores and re-runs it.
        document.deletePanel(statID)
        #expect(document.dashboard.panel(statID) == nil)
        #expect(model.runner.state(for: statID) == .idle)
        document.undo()
        #expect(document.dashboard.panel(statID) != nil)
        try await UITest.waitUntil("the restored panel ran again") {
            statValue(model.runner.state(for: statID)) == 42
        }

        // Refresh re-runs everything; leaving the section stops the runner and keeps the results.
        let generation = model.refreshGeneration
        model.refresh()
        #expect(model.refreshGeneration == generation + 1)
        model.deactivate()
        #expect(!model.runner.isStarted)
        #expect(isLoaded(model.runner.state(for: copy.id)))
        await document.save()
        let stored = try #require(try await runtime.loadDashboard(slug: Dashboard.homeSlug))
        #expect(stored.panels.count == 4)
        await runtime.stop()
    }

    @Test("a section that disappears while loading never starts the runner")
    func deactivateDuringLoad() async throws {
        let store = GatedDashboardStore()
        let model = DashboardModel(store: store, autosaveDelay: nil)
        let activation = Task { await model.activate() }
        try await UITest.waitUntil("the load is waiting on the store") { await store.isWaiting }
        model.deactivate()
        await store.open()
        await activation.value
        #expect(model.document != nil)
        #expect(!model.runner.isStarted)
    }

    @Test("editor Save adds a new panel or replaces the edited one, one undo entry each")
    func editorSave() async throws {
        let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
        await model.activate()
        let document = try #require(model.document)
        model.requestAddPanel()
        var panel = try #require(model.editorPanel(for: .new))
        panel.title = "Lamps"
        panel.sql = "SELECT 1"
        model.savePanel(panel, for: .new)
        #expect(model.panelEditor == nil)
        #expect(document.dashboard.panels.map(\.title) == ["Lamps"])
        #expect(document.selectedPanelID == panel.id)
        #expect(document.undoStack.undoCount == 1)

        panel.title = "Lamps on"
        model.savePanel(panel, for: .edit(panel.id))
        #expect(document.dashboard.panel(panel.id)?.title == "Lamps on")
        #expect(document.undoStack.undoCount == 2)
        #expect(model.editorPanel(for: .edit(UUID())) == nil)
    }

    @Test("onPanelsChange fires for panel edits and undo, not for selection or layout mode")
    func panelsChangeHook() {
        let document = DashboardDocument(dashboard: .makeHome(), save: nil)
        var calls: [[Panel]] = []
        document.onPanelsChange = { calls.append($0) }
        let id = document.addNewPanel()
        #expect(calls.count == 1)
        document.selectedPanelID = nil
        document.toggleEditingLayout()
        #expect(calls.count == 1)
        document.duplicatePanel(id)
        #expect(calls.last?.count == 2)
        document.undo()
        #expect(calls.last?.count == 1)
        #expect(document.duplicatePanel(UUID()) == nil)
    }
}

/// A store whose `ensureHome()` waits until ``open()``.
private actor GatedDashboardStore: DashboardStore {
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    var isWaiting: Bool {
        waiter != nil
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }

    func ensureHome() async throws -> Dashboard {
        if !isOpen {
            await withCheckedContinuation { waiter = $0 }
        }
        return Dashboard.makeHome()
    }

    func seedAutomationHealth() async throws -> Bool {
        false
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
