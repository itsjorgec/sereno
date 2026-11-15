// DashboardImportTests — dashboards through the import sheet (D-127): the plan (tables read, missing user tables,
// a refused table blocks, conflicts), ⌘V on the Dashboards list page, Replace / Import as copy, a file import, and
// File › Export… writing back exactly what the store holds.

import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard import plan")
struct DashboardImportPlanTests {
    static func data(_ dashboard: Dashboard = Dashboard.automationHealth()) throws -> Data {
        try DashboardExportDocument.encode(.make(dashboard: dashboard, appVersion: "0.2.0", exportedAt: UITest.t0))
    }

    static func humidity(_ sql: String? = nil) -> Dashboard {
        var panels = Dashboard.humidityPanels(source: .userTable)
        if let sql {
            panels[0].sql = sql
        }
        return Dashboard(slug: "humidity", name: "Humidity", timeRange: .object(["preset": "30d"]), panels: panels)
    }

    @Test func showsNamePanelsAndTablesRead() throws {
        let plan = try DashboardImportPlan(data: Self.data(), context: DashboardImportContext())
        #expect(plan.name == "Automation health")
        #expect(plan.panelCount == 5)
        #expect(plan.tables == ["builtin_flow_runs", "builtin_flows"])
        #expect(plan.missingTables.isEmpty, "built-in views always exist")
        #expect(!plan.blocked)
        #expect(plan.conflict == nil)
        #expect(ImportText.dashboardSummary(plan) == "5 panels · reads builtin_flow_runs, builtin_flows")
    }

    @Test func aMissingUserTableIsAWarningNotAnError() throws {
        let missing = try DashboardImportPlan(data: Self.data(Self.humidity()), context: DashboardImportContext())
        #expect(missing.missingTables == ["user_humidity"])
        #expect(!missing.blocked)
        let present = try DashboardImportPlan(
            data: Self.data(Self.humidity()), context: DashboardImportContext(userTables: ["humidity"])
        )
        #expect(present.missingTables.isEmpty)
    }

    @Test func aRefusedTableBlocksTheImport() throws {
        let plan = try DashboardImportPlan(
            data: Self.data(Self.humidity("SELECT count(*) FROM runs")), context: DashboardImportContext()
        )
        #expect(plan.blocked)
        #expect(plan.errors.map(\.code) == [.forbiddenTable])
        #expect(plan.errors.first?.panelTitle == "Average humidity")
        #expect(plan.tables.contains("runs"))
        #expect(throws: ImportFileError.blocked) { try plan.importedDashboard() }
    }

    @Test func anUndecodableDocumentThrowsTheValidatorsMessage() throws {
        let text = try #require(String(bytes: Self.data(), encoding: .utf8))
            .replacingOccurrences(of: "\"automation_health\"", with: "\"Automation Health\"")
        #expect {
            try DashboardImportPlan(data: Data(text.utf8), context: DashboardImportContext())
        } throws: { error in
            guard case let ImportFileError.unreadableDashboard(message) = error else { return false }
            return message.contains("Automation Health")
        }
    }

    @Test func importModeDecidesIdentity() throws {
        let stored = Dashboard.automationHealth()
        var renamed = Dashboard.automationHealth()
        renamed.name = "Run health"
        let context = DashboardImportContext(slugs: [stored.slug, "automation_health_2"], existing: stored)
        var plan = try DashboardImportPlan(data: Self.data(renamed), context: context)
        let conflict = try #require(plan.conflict)
        #expect(conflict.changes == ["Name: Automation health → Run health"])
        #expect(plan.resolution == .copy, "a copy is the default, as for Flows")

        let copy = try plan.importedDashboard()
        #expect(copy.slug == "automation_health_3")
        #expect(copy.id != stored.id && copy.id != renamed.id)
        #expect(Set(copy.panels.map(\.id)).isDisjoint(with: renamed.panels.map(\.id)), "new panel ids")
        #expect(copy.timeRange == renamed.timeRange)
        #expect(copy.panels.map(\.sql) == renamed.panels.map(\.sql))

        plan.resolution = .replace
        #expect(plan.isReplacing)
        let replacement = try plan.importedDashboard()
        #expect(replacement.id == stored.id)
        #expect(replacement.slug == stored.slug)
        #expect(replacement.name == "Run health")
        #expect(replacement.panels.map(\.id) == renamed.panels.map(\.id))

        let fresh = try DashboardImportPlan(data: Self.data(renamed), context: DashboardImportContext())
        let new = try fresh.importedDashboard()
        #expect(new.id != renamed.id, "a new import gets its own identity")
        #expect(new.slug == renamed.slug)
        #expect(new.panels.map(\.id) == renamed.panels.map(\.id))
    }

    @Test func conflictLinesNameEachChange() {
        let stored = Self.humidity()
        #expect(ImportText.changes(from: stored, to: stored) == ["No changes to the name, panels or time range."])
        var incoming = stored
        incoming.panels.removeLast()
        incoming.timeRange = .object(["preset": "7d"])
        incoming.description = "New"
        #expect(ImportText.changes(from: stored, to: incoming) == [
            "Description changes", "Panels: 3 → 2", "Time range changes",
        ])
        var edited = stored
        edited.panels[1].sql = "SELECT 1"
        #expect(ImportText.changes(from: stored, to: edited) == ["Panels: 3, some changed"])
    }

    @Test func classifiesDocumentsByFormat() throws {
        let dashboard = try Self.data()
        #expect(ImportPlan.isDashboardDocument(dashboard))
        #expect(!ImportPlan.isFlowDocument(dashboard))
        #expect(try !ImportPlan.isDashboardDocument(ImportFixtures.data()))
        #expect(!ImportPlan.isDashboardDocument(Data(#"{"format":"sereno.dashboard","dashboard":"x"}"#.utf8)))
        #expect(!ImportPlan.isDashboardDocument(Data("SELECT 1".utf8)))
        #expect(ImportPlan.dashboardSlug(in: dashboard) == Dashboard.automationHealthSlug)
        let plan = try ImportPlan.make(data: dashboard, devices: [], credentialNames: []) { _ in nil }
        #expect(plan.dashboardPlan?.name == "Automation health")
        #expect(plan.flowPlan == nil)
    }
}

@Suite("Import a dashboard", .timeLimit(.minutes(1)))
@MainActor
struct DashboardImportTests {
    private func model(clipboard: MemoryClipboard = MemoryClipboard()) async throws -> (AppModel, AppRuntime) {
        let runtime = try await ImportFixtures.runtime(devices: [])
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: clipboard, autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        model.selectedSection = .dashboards
        model.showDashboardList()
        return (model, runtime)
    }

    private static func text(_ dashboard: Dashboard = DashboardImportPlanTests.humidity()) throws -> String {
        try #require(String(bytes: DashboardImportPlanTests.data(dashboard), encoding: .utf8))
    }

    @Test("⌘V on the list page opens the sheet; Import saves the dashboard with its time range and opens it")
    func pasteBecomesADashboard() async throws {
        let clipboard = try MemoryClipboard(string: Self.text())
        let (model, runtime) = try await model(clipboard: clipboard)
        #expect(model.pasteDashboard())
        let pasted = try #require(model.pendingPaste)
        #expect(model.isNavigationBlocked, "the sheet is up")
        let sheet = try #require(await model.makeImportModel(pasted: pasted))
        let plan = try #require(sheet.dashboardPlan)
        #expect(plan.missingTables == ["user_humidity"])
        #expect(sheet.canImport)

        let slug = try #require(await sheet.performDashboard())
        #expect(slug == "humidity")
        #expect(model.dashboardRoute == .open("humidity"))
        #expect(model.selectedSection == .dashboards)
        #expect(model.pendingPaste == nil)
        #expect(model.message == "Imported dashboard 'Humidity'")
        let stored = try #require(await runtime.loadDashboard(slug: "humidity"))
        #expect(stored.timeRange == .object(["preset": "30d"]))
        #expect(stored.panels.map(\.sql) == DashboardImportPlanTests.humidity().panels.map(\.sql))
        #expect(model.dashboardList?.summaries.contains { $0.slug == "humidity" } == true)
        await model.stop()
        await runtime.stop()
    }

    @Test("a second import of the slug offers Replace (same identity) or Import as copy (_2, new panel ids)")
    func replaceOrCopy() async throws {
        let (model, runtime) = try await model()
        let original = DashboardImportPlanTests.humidity()
        try await runtime.saveDashboard(original)
        var edited = original
        edited.name = "Humidity v2"
        let data = try DashboardImportPlanTests.data(edited)

        let copySheet = try #require(await model.makeImportModel(pasted: data))
        #expect(copySheet.dashboardPlan?.conflict?.existing.id == original.id)
        #expect(await copySheet.performDashboard() == "humidity_2")
        let copy = try #require(await runtime.loadDashboard(slug: "humidity_2"))
        #expect(copy.id != original.id)
        #expect(Set(copy.panels.map(\.id)).isDisjoint(with: original.panels.map(\.id)))

        let replaceSheet = try #require(await model.makeImportModel(pasted: data))
        replaceSheet.resolution = .replace
        #expect(await replaceSheet.performDashboard() == "humidity")
        let replaced = try #require(await runtime.loadDashboard(slug: "humidity"))
        #expect(replaced.id == original.id)
        #expect(replaced.name == "Humidity v2")
        #expect(try await runtime.dashboards().map(\.slug).filter { $0.rawValue.hasPrefix("humidity") }.count == 2)
        await model.stop()
        await runtime.stop()
    }

    @Test("Replace over the open dashboard reloads it instead of letting the old document save back")
    func replaceTheOpenDashboard() async throws {
        let (model, runtime) = try await model()
        let original = DashboardImportPlanTests.humidity()
        try await runtime.saveDashboard(original)
        model.openDashboard("humidity")
        let section = model.dashboardModel()
        await section.activate(slug: "humidity")
        #expect(section.document?.dashboard.name == "Humidity")

        var edited = original
        edited.name = "Humidity v2"
        let sheet = try #require(await model.makeImportModel(pasted: DashboardImportPlanTests.data(edited)))
        sheet.resolution = .replace
        #expect(await sheet.performDashboard() == "humidity")
        #expect(section.document?.dashboard.name == "Humidity v2", "the page shows the imported dashboard")
        await section.flush()
        #expect(try await runtime.loadDashboard(slug: "humidity")?.name == "Humidity v2")
        section.deactivate()
        await model.stop()
        await runtime.stop()
    }

    @Test("a refused table keeps Import disabled and saves nothing")
    func refusedTableSavesNothing() async throws {
        let (model, runtime) = try await model()
        let data = try DashboardImportPlanTests
            .data(DashboardImportPlanTests.humidity("SELECT * FROM action_executions"))
        let sheet = try #require(await model.makeImportModel(pasted: data))
        #expect(sheet.dashboardPlan?.blocked == true)
        #expect(!sheet.canImport)
        #expect(await sheet.performDashboard() == nil)
        #expect(try await runtime.loadDashboard(slug: "humidity") == nil)
        await model.stop()
        await runtime.stop()
    }

    @Test("anything but a dashboard document does nothing; a broken one reports as a pasted dashboard")
    func pasteRules() async throws {
        let clipboard = MemoryClipboard()
        let (model, runtime) = try await model(clipboard: clipboard)
        clipboard.string = try String(bytes: ImportFixtures.data(), encoding: .utf8)
        #expect(!model.pasteDashboard(), "a Flow document is the Flows list's")
        clipboard.string = "SELECT * FROM user_humidity"
        #expect(!model.pasteDashboard())
        clipboard.string = nil
        #expect(!model.pasteDashboard())
        #expect(model.pendingPaste == nil)

        clipboard.string = try Self.text().replacingOccurrences(of: "\"line\"", with: "\"pie\"")
        #expect(model.pasteDashboard())
        let broken = try #require(model.pendingPaste)
        #expect(await model.makeImportModel(pasted: broken) == nil)
        #expect(model.pendingPaste == nil)
        #expect(model.message?.hasPrefix("Could not import the pasted dashboard: ") == true)
        #expect(model.message?.contains("pie") == true)
        await model.stop()
        await runtime.stop()
    }

    @Test("File › Import… reads a .dashboard.json like a .flow.json")
    func fileImport() async throws {
        let (model, runtime) = try await model()
        let url = try ImportFixtures.file(DashboardImportPlanTests.data(), name: "automation_health.dashboard.json")
        model.importFile(url)
        let sheet = try #require(await model.makeImportModel(for: url))
        #expect(sheet.dashboardPlan?.panelCount == 5)
        await model.stop()
        await runtime.stop()
    }

    @Test("Export… writes the stored dashboard as <slug>.dashboard.json that imports back unchanged")
    func exportRoundTrips() async throws {
        let (model, runtime) = try await model()
        let original = DashboardImportPlanTests.humidity()
        try await runtime.saveDashboard(original)
        let export = try await model.dashboardExport(slug: "humidity", appVersion: "0.2.0 (1)", at: UITest.t0)
        #expect(export.filename == "humidity.dashboard.json")
        let document = try DashboardExportDocument.decode(export.data)
        #expect(document.dashboard == original)
        #expect(document.appVersion == "0.2.0 (1)")
        #expect(DocumentReport(validating: export.data).lines.isEmpty)
        let sheet = try #require(await model.makeImportModel(pasted: export.data))
        #expect(sheet.dashboardPlan?.conflict?.changes == ["No changes to the name, panels or time range."])
        await #expect(throws: DashboardStoreError.self) {
            try await model.dashboardExport(slug: "gone", appVersion: "0", at: UITest.t0)
        }
        await model.stop()
        await runtime.stop()
    }
}
