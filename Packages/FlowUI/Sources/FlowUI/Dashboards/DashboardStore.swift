// DashboardStore — where the Dashboards section loads and saves dashboards (ADR 0031 §1, §5; D-63). The section
// model and `DashboardDocument` see only this protocol, so the runtime seam (task 8.4) slots in behind
// `RuntimeDashboardStore` without touching them, and previews and tests use `InMemoryDashboardStore`.

import FlowEngine
import FlowServices
import Foundation

/// Loads and saves dashboards for the Dashboards section (ADR 0031 §1).
public protocol DashboardStore: Sendable {
    /// The wave-1 "Home" dashboard (`home`), created and saved on the first call (D-63).
    func ensureHome() async throws -> Dashboard
    /// Saves `dashboard` by id (one write transaction, ADR 0031 §1).
    func save(_ dashboard: Dashboard) async throws
}

/// Why a store could not answer.
public enum DashboardStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The runtime has no dashboard storage yet.
    case unavailable
    /// A scripted failure (`InMemoryDashboardStore.fail(with:)`).
    case failed(String)

    public var description: String {
        switch self {
        case .unavailable: "Dashboards are not available yet."
        case let .failed(message): message
        }
    }
}

/// The store the app uses: the runtime's dashboard seam (ADR 0031 §1, task 8.4).
public struct RuntimeDashboardStore: DashboardStore {
    public let runtime: AppRuntime

    public init(runtime: AppRuntime) {
        self.runtime = runtime
    }

    public func ensureHome() async throws -> Dashboard {
        // TODO(8.4): `try await runtime.ensureHomeDashboard()` once `AppRuntime+Dashboards` merges; the seam
        // also brings `loadDashboard(slug:)`, `dashboards()`, `runPanelQuery(_:)` and
        // `dashboardRefreshSignals()` (panels, task 8.7).
        throw DashboardStoreError.unavailable
    }

    public func save(_: Dashboard) async throws {
        // TODO(8.4): `try await runtime.saveDashboard(dashboard)`.
        throw DashboardStoreError.unavailable
    }
}

/// A store in memory, for previews and tests. Counts how often it created Home and saved.
public actor InMemoryDashboardStore: DashboardStore {
    public private(set) var dashboards: [Slug: Dashboard]
    public private(set) var homeCreations = 0
    public private(set) var saves: [Dashboard] = []
    private var failure: String?

    public init(dashboards: [Dashboard] = []) {
        self.dashboards = Dictionary(dashboards.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
    }

    /// Makes every later call throw `DashboardStoreError.failed(message)`; `nil` clears it.
    public func fail(with message: String?) {
        failure = message
    }

    public func ensureHome() async throws -> Dashboard {
        if let failure {
            throw DashboardStoreError.failed(failure)
        }
        if let home = dashboards[Dashboard.homeSlug] {
            return home
        }
        let home = Dashboard.makeHome()
        dashboards[home.slug] = home
        homeCreations += 1
        return home
    }

    public func save(_ dashboard: Dashboard) async throws {
        if let failure {
            throw DashboardStoreError.failed(failure)
        }
        dashboards[dashboard.slug] = dashboard
        saves.append(dashboard)
    }
}
