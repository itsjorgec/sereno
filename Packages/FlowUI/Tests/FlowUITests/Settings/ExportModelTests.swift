// ExportModelTests — Settings › Advanced › Export (ADR 0029 §2–4): the document lands in `pendingExport` with the
// right filename, the busy state guards re-entry, failures leave a note.

import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import Testing
import UniformTypeIdentifiers

@Suite("Export model")
@MainActor
struct ExportModelTests {
    static let utc = TimeZone(identifier: "UTC") ?? .gmt

    func make(_ runtime: AppRuntime, timeZone: TimeZone = utc) throws -> (AppModel, ExportModel) {
        let app = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil
        )
        let export = ExportModel(
            app: app, timeZone: timeZone, logs: LogCollector(maxEntries: 5), now: { UITest.t0 }
        )
        return (app, export)
    }

    func started() async throws -> (AppModel, ExportModel) {
        let runtime = UITest.runtime()
        await runtime.start()
        try await runtime.createFlow(name: "Porch lights")
        return try make(runtime)
    }

    @Test("Export everything… hands a sereno.backup JSON to the save panel")
    func exportEverything() async throws {
        let (app, export) = try await started()
        await export.exportEverything()
        let pending = try #require(app.pendingExport)
        #expect(pending.filename == "sereno-backup-2026-09-30.json")
        let backup = try BackupDocument.decode(pending.data)
        #expect(backup.flows.map(\.flow.name) == ["Porch lights"])
        #expect(export.note?.hasPrefix("Backup ready: 1 Flow, 0 tables, 0 dashboards, ") == true)
        #expect(!export.noteIsError)
        #expect(!export.isBusy)
        await app.runtime.stop()
    }

    @Test("the backup counts dashboards and holds the open dashboard's unsaved edit (D-127)")
    func exportEverythingSavesTheOpenDashboard() async throws {
        let (app, export) = try await started()
        let section = app.dashboardModel()
        await section.open(slug: Dashboard.homeSlug)
        let document = try #require(section.document)
        document.update { $0.name = "Home, renamed" }
        #expect(try await app.runtime.loadDashboard(slug: Dashboard.homeSlug)?.name == "Home", "not saved yet")
        await export.exportEverything()
        let backup = try BackupDocument.decode(#require(app.pendingExport).data)
        #expect(backup.dashboards.map(\.dashboard.name) == ["Home, renamed"])
        #expect(export.note?.hasPrefix("Backup ready: 1 Flow, 0 tables, 1 dashboard, ") == true)
        await section.close()
        await app.runtime.stop()
    }

    @Test("Export diagnostics… hands a sereno.diagnostics JSON to the save panel")
    func exportDiagnostics() async throws {
        let (app, export) = try await started()
        app.hostStatus.bridgeLoaded = true
        await export.exportDiagnostics()
        let pending = try #require(app.pendingExport)
        #expect(pending.filename == "sereno-diagnostics-2026-09-30-1200.json")
        let report = try DiagnosticsReport.decode(pending.data)
        #expect(report.format == "sereno.diagnostics")
        #expect(report.app.bridgeLoaded)
        #expect(report.app.idiom == "macos")
        #expect(report.flows.count == 1)
        #expect(export.note?.hasPrefix("Diagnostics ready: ") == true)
        #expect(export.note?.contains("log line") == true)
        await app.runtime.stop()
    }

    @Test("the exported file is JSON: .json filename, the save panel's JSON type, sorted pretty output")
    func jsonContentType() async throws {
        let (app, export) = try await started()
        await export.exportEverything()
        let pending = try #require(app.pendingExport)
        #expect(pending.filename.hasSuffix(".json"))
        #expect(FlowExportFile.readableContentTypes == [.json])
        let text = try #require(String(data: pending.data, encoding: .utf8))
        #expect(text.hasPrefix("{\n"))
        #expect(try JSONDecoder().decode(JSONValue.self, from: pending.data).objectValue?["format"] == "sereno.backup")
        await app.runtime.stop()
    }

    @Test("a stopped runtime: the backup fails with a note, nothing goes to the save panel")
    func backupFailure() async throws {
        let (app, export) = try make(UITest.runtime())
        await export.exportEverything()
        #expect(app.pendingExport == nil)
        #expect(export.noteIsError)
        #expect(export.note == "Could not export everything: Sereno is still starting. Try again in a moment.")
        #expect(!export.isBusy)
    }

    @Test("diagnostics still export from a stopped runtime (sections empty, errors listed)")
    func diagnosticsWhenStopped() async throws {
        let (app, export) = try make(UITest.runtime())
        await export.exportDiagnostics()
        let report = try DiagnosticsReport.decode(#require(app.pendingExport).data)
        #expect(report.runtime.state == "stopped")
        #expect(!report.errors.isEmpty)
        #expect(!export.noteIsError)
    }

    @Test("busy while building; a second request meanwhile is ignored")
    func busyGuardsReentry() async throws {
        let (app, export) = try make(UITest.runtime())
        let (gate, open) = AsyncStream<Void>.makeStream()
        let first = Task {
            await export.run(.everything) {
                for await _ in gate {
                    break
                }
                return (Data("{}".utf8), "first")
            }
        }
        try await UITest.waitUntil("busy") { export.isBusy }
        await export.run(.diagnostics) { (Data("{}".utf8), "second") }
        #expect(export.note == nil, "the second call did nothing")
        open.yield()
        await first.value
        #expect(!export.isBusy)
        #expect(export.note == "first")
        #expect(app.pendingExport?.filename == "sereno-backup-2026-09-30.json")
    }

    @Test("a thrown build error becomes a danger note and clears busy")
    func buildErrorNote() async throws {
        struct Boom: LocalizedError {
            var errorDescription: String? {
                "disk full"
            }
        }
        let (app, export) = try make(UITest.runtime())
        await export.run(.diagnostics) { throw Boom() }
        #expect(export.note == "Could not export diagnostics: disk full")
        #expect(export.noteIsError)
        #expect(app.pendingExport == nil)
        #expect(!export.isBusy)
    }

    @Test("filenames use the local date and, for diagnostics, the 24-hour time")
    func filenames() throws {
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        let (_, export) = try make(UITest.runtime(), timeZone: chicago)
        #expect(export.filename(.everything, at: UITest.t0) == "sereno-backup-2026-09-30.json")
        #expect(export.filename(.diagnostics, at: UITest.t0) == "sereno-diagnostics-2026-09-30-0700.json")
        let late = UITest.t0.addingTimeInterval(13 * 3600 + 5 * 60) // 01:05 UTC next day = 20:05 Chicago
        #expect(export.filename(.diagnostics, at: late) == "sereno-diagnostics-2026-09-30-2005.json")
    }

    @Test("both exports ask for Touch ID; a refusal writes nothing and leaves the note (ADR 0038)")
    func exportsAsk() async throws {
        let runtime = UITest.runtime()
        await runtime.start()
        let stub = StubHostServices()
        stub.status.sensitiveConfirmation = .on
        stub.answer = false
        let app = try AppModel(
            runtime: runtime, services: stub, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil
        )
        let export = ExportModel(app: app, timeZone: Self.utc, logs: LogCollector(maxEntries: 5), now: { UITest.t0 })
        await export.exportEverything()
        await export.exportDiagnostics()
        #expect(stub.reasons == ["export everything Sereno stores to a file", "export diagnostics to a file"])
        #expect(app.pendingExport == nil)
        #expect(export.note == nil)
        #expect(!export.isBusy)

        stub.answer = true
        await export.exportDiagnostics()
        #expect(stub.reasons.count == 3)
        #expect(app.pendingExport?.filename == "sereno-diagnostics-2026-09-30-1200.json")
        await runtime.stop()
    }

    @Test("note counts are singular for one")
    func counts() {
        #expect(ExportModel.count(1, "Flow") == "1 Flow")
        #expect(ExportModel.count(3, "table") == "3 tables")
        #expect(ExportModel.count(0, "log line") == "0 log lines")
    }

    @Test("the app info carries the bridge flag and a version line")
    func appInfo() throws {
        let (app, export) = try make(UITest.runtime())
        #expect(!export.appInfo.bridgeLoaded)
        app.hostStatus.bridgeLoaded = true
        #expect(export.appInfo.bridgeLoaded)
        #expect(export.appInfo.versionLine.contains("("))
    }

    @Test("the pane explains that credential values are never exported")
    func explanation() {
        #expect(ExportGroup.explanation.hasPrefix("Backups and diagnostics never contain credential values."))
    }
}
