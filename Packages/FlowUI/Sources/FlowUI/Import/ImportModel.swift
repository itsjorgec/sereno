// ImportModel — the import sheet's state and its Import action (PRD §10, ADR 0029 §1, D-39; dashboards D-127).

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation

/// Holds one import's plan and the user's choices; `perform()` saves the Flow disabled through
/// `AppRuntime.importFlow` and opens it, or saves the dashboard through the Dashboards store and opens it.
@MainActor
@Observable
public final class ImportModel {
    public private(set) var plan: ImportPlan
    public private(set) var isImporting = false
    /// Why the last Import failed, shown in the sheet.
    public var error: String?
    @ObservationIgnored let app: AppModel

    public init(plan: ImportPlan, app: AppModel) {
        self.plan = plan
        self.app = app
    }

    /// The Flow plan, or `nil` for a dashboard or a backup.
    public var flowPlan: FlowImportPlan? {
        plan.flowPlan
    }

    /// The dashboard plan, or `nil` for a Flow or a backup (D-127).
    public var dashboardPlan: DashboardImportPlan? {
        plan.dashboardPlan
    }

    public var canImport: Bool {
        guard !isImporting else { return false }
        switch plan {
        case let .flow(flowPlan): return !flowPlan.blocked
        case let .dashboard(dashboardPlan): return !dashboardPlan.blocked
        case .backup: return false
        }
    }

    public var resolution: FlowImportPlan.Resolution {
        get { flowPlan?.resolution ?? dashboardPlan?.resolution ?? .copy }
        set {
            switch plan {
            case var .flow(flowPlan):
                flowPlan.resolution = newValue
                plan = .flow(flowPlan)
            case var .dashboard(dashboardPlan):
                dashboardPlan.resolution = newValue
                plan = .dashboard(dashboardPlan)
            case .backup:
                break
            }
        }
    }

    /// Chooses a device for `ref`; `nil` leaves it unmapped.
    public func select(_ device: DeviceID?, for ref: Slug) {
        update { $0.select(device, for: ref) }
    }

    /// Cancel / Close: drops the pending import (a file or a pasted document), which dismisses the sheet.
    public func cancel() {
        app.clearPendingImport()
    }

    /// Builds the Flow from the mapping, saves it disabled (replacing the stored Flow when chosen), puts it in the
    /// list, opens it and says so. On failure the sheet stays with `error` set.
    @discardableResult
    public func perform() async -> Flow? {
        if dashboardPlan != nil {
            await performDashboard()
            return nil
        }
        guard let flowPlan, canImport else { return nil }
        isImporting = true
        defer { isImporting = false }
        error = nil
        do {
            let flow = try flowPlan.importedFlow()
            let replacing = flowPlan.replacingID
            if let replacing, replacing == app.openFlowID {
                // The editor must not autosave the old graph over the import.
                await app.document?.flush()
                app.document?.cancelAutosave()
                app.open(nil)
            }
            let saved = try await app.runtime.importFlow(flow, replacing: replacing)
            app.replace(saved)
            if app.runSummaries[saved.id] == nil {
                app.runSummaries[saved.id] = .never
            }
            app.selectedSection = .flows
            app.open(saved.id)
            app.message = ImportText.importedMessage(name: saved.name)
            app.clearPendingImport()
            return saved
        } catch {
            AppModel.logger.error("import failed: \(String(describing: error), privacy: .public)")
            self.error = "Could not import the Flow: \(error)"
            return nil
        }
    }

    /// Saves the dashboard (over the stored one on Replace, which is first dropped from the open-dashboard model so
    /// a pending autosave cannot write the old one back), lists it, opens it and says so (D-127). On failure the
    /// sheet stays with `error` set. Returns the saved slug.
    @discardableResult
    public func performDashboard() async -> Slug? {
        guard let dashboardPlan, canImport else { return nil }
        isImporting = true
        defer { isImporting = false }
        error = nil
        do {
            let dashboard = try dashboardPlan.importedDashboard()
            try await app.dashboardListModel().importDashboard(dashboard, replacing: dashboardPlan.isReplacing)
            let wasShowing = app.selectedSection == .dashboards && app.dashboardRoute == .open(dashboard.slug)
            app.openDashboard(dashboard.slug)
            if wasShowing {
                // The page is already on this slug, so its `.task(id:)` will not run again for the new document.
                await app.dashboardModel().activate(slug: dashboard.slug)
            }
            app.message = ImportText.importedDashboardMessage(name: dashboard.name)
            app.clearPendingImport()
            return dashboard.slug
        } catch {
            AppModel.logger.error("dashboard import failed: \(String(describing: error), privacy: .public)")
            self.error = "Could not import the dashboard: \(error)"
            return nil
        }
    }

    private func update(_ change: (inout FlowImportPlan) -> Void) {
        guard case var .flow(flowPlan) = plan else { return }
        change(&flowPlan)
        plan = .flow(flowPlan)
    }
}
