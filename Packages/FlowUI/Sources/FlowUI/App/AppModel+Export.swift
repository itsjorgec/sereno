// AppModel+Export — File › Export… (⌘⇧E) for the open dashboard (D-127, ADR 0031 §2): the stored dashboard as a
// `sereno.dashboard` document, through `SecretRedactor` like every export, handed to the shell's save panel
// (`pendingExport`, ADR 0018 / ADR 0029 §4). The Flow half is `requestExport(_:)` in `AppModel+Flows`.

import FlowEngine
import FlowFormat
import FlowServices
import Foundation

public extension AppModel {
    /// The open dashboard's export: its pending edits are saved first, then the stored dashboard is read back, so
    /// the file holds exactly what the database does. Throws when it is gone.
    func dashboardExport(slug: Slug, appVersion: String, at date: Date) async throws -> FlowExport {
        let section = dashboardModel()
        if section.slug == slug {
            await section.flush()
        }
        guard let dashboard = try await section.store.load(slug: slug) else {
            throw DashboardStoreError("The dashboard “\(slug)” no longer exists.")
        }
        let document = SecretRedactor().redact(
            DashboardExportDocument.make(dashboard: dashboard, appVersion: appVersion, exportedAt: date)
        )
        return try FlowExport(
            data: DashboardExportDocument.encode(document), filename: "\(slug.rawValue).dashboard.json"
        )
    }

    /// File › Export… on an open dashboard: builds the document and hands it to the save panel; a failure shows a
    /// message instead.
    func requestDashboardExport(_ slug: Slug) async {
        do {
            let version = AppInfo(bundle: .main, idiom: "", bridgeLoaded: false).versionLine
            pendingExport = try await dashboardExport(slug: slug, appVersion: version, at: now())
        } catch {
            report(error, doing: "export the dashboard")
        }
    }
}
