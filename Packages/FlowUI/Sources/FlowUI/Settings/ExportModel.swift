// ExportModel — Settings › Advanced › Export: "Export everything…" (backup) and "Export diagnostics…" (ADR 0029
// §2–4). Builds the document through the runtime, hands it to the shell's save panel through
// `AppModel.pendingExport`, and keeps a one-line note for the pane.

import FlowFormat
import FlowServices
import Foundation
import Observation
#if canImport(UIKit)
    import UIKit
#endif

@MainActor
@Observable
final class ExportModel {
    enum Kind: Sendable, Hashable {
        case everything
        case diagnostics

        /// The Touch ID prompt's reason (ADR 0038 §4).
        var reason: String {
            switch self {
            case .everything: SensitiveReason.exportEverything
            case .diagnostics: SensitiveReason.exportDiagnostics
            }
        }
    }

    @ObservationIgnored let app: AppModel
    @ObservationIgnored private let bundle: Bundle
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let logs: LogCollector
    @ObservationIgnored private let now: @MainActor () -> Date

    /// An export is being built; both buttons are disabled.
    private(set) var isBusy = false
    /// "Backup ready: 3 Flows, 2 tables, 1.2 MB", or what went wrong.
    private(set) var note: String?
    private(set) var noteIsError = false

    init(
        app: AppModel,
        bundle: Bundle = .main,
        timeZone: TimeZone = .current,
        logs: LogCollector = LogCollector(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.app = app
        self.bundle = bundle
        self.timeZone = timeZone
        self.logs = logs
        self.now = now
    }

    /// The app's identity for the report and the backup's `app_version`.
    var appInfo: AppInfo {
        AppInfo(bundle: bundle, idiom: Self.idiom, bridgeLoaded: app.hostStatus.bridgeLoaded)
    }

    /// `UIDevice.current.userInterfaceIdiom` (`mac` under Catalyst), or `macos` outside UIKit.
    static var idiom: String {
        #if canImport(UIKit)
            switch UIDevice.current.userInterfaceIdiom {
            case .mac: "mac"
            case .pad: "pad"
            case .phone: "phone"
            case .vision: "vision"
            case .tv: "tv"
            case .carPlay: "carplay"
            default: "unspecified"
            }
        #else
            "macos"
        #endif
    }

    // MARK: - Actions

    /// "Export everything…": every Flow, settings, credential names and tables → the save panel.
    func exportEverything() async {
        await run(.everything) { [self] in
            // Pending edits of the open Flow and the open dashboard are saved first, so the backup holds what the
            // canvas and the dashboard page show (D-127).
            await app.document?.flush()
            await app.dashboards?.flush()
            let backup = try await app.runtime.backupDocument(appVersion: appInfo.versionLine)
            let data = try BackupDocument.encode(backup)
            let flows = Self.count(backup.flows.count, "Flow")
            let tables = Self.count(backup.tables.count, "table")
            let dashboards = Self.count(backup.dashboards.count, "dashboard")
            return (data, "Backup ready: \(flows), \(tables), \(dashboards), \(Self.size(data.count))")
        }
    }

    /// "Export diagnostics…": status, settings, Flows, devices, recent runs and this launch's log → the save panel.
    func exportDiagnostics() async {
        await run(.diagnostics) { [self] in
            let report = await app.runtime.diagnosticsReport(app: appInfo, logs: logs)
            let data = try report.encoded()
            let lines = Self.count(report.log.count, "log line")
            return (data, "Diagnostics ready: \(Self.size(data.count)), \(lines)")
        }
    }

    /// Runs one export: busy while `build` runs, a second call meanwhile is ignored; the result goes to the save
    /// panel and the note. Both exports ask for Touch ID first (ADR 0038 §2 rule 3); a refusal builds and writes
    /// nothing and leaves the note as it was.
    func run(_ kind: Kind, build: @MainActor () async throws -> (Data, String)) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        guard await app.confirmSensitive(kind.reason) else { return }
        let date = now()
        do {
            let (data, summary) = try await build()
            app.pendingExport = FlowExport(data: data, filename: filename(kind, at: date))
            note = summary
            noteIsError = false
        } catch {
            AppModel.logger.error("export failed: \(String(describing: error), privacy: .public)")
            note = Self.failure(kind, error)
            noteIsError = true
        }
    }

    // MARK: - Text

    /// `sereno-backup-2026-10-01.json` / `sereno-diagnostics-2026-10-01-1405.json`, in the local time zone.
    func filename(_ kind: Kind, at date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        switch kind {
        case .everything:
            return "sereno-backup-\(day).json"
        case .diagnostics:
            let time = String(format: "%02d%02d", parts.hour ?? 0, parts.minute ?? 0)
            return "sereno-diagnostics-\(day)-\(time).json"
        }
    }

    static func count(_ value: Int, _ noun: String) -> String {
        "\(value.formatted(.number.grouping(.automatic))) \(noun)\(value == 1 ? "" : "s")"
    }

    static func size(_ bytes: Int) -> String {
        ByteText.string(bytes)
    }

    static func failure(_ kind: Kind, _ error: any Error) -> String {
        let what = kind == .everything ? "Could not export everything" : "Could not export diagnostics"
        if let runtimeError = error as? AppRuntimeError, runtimeError == .notRunning {
            return "\(what): Sereno is still starting. Try again in a moment."
        }
        return "\(what): \(error.localizedDescription)"
    }
}
