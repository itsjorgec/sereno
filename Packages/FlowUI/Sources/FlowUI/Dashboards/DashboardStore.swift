// DashboardStore — where the Dashboards section loads and saves dashboards (ADR 0031 §1, §5; D-63). The section
// model and `DashboardDocument` see only this protocol: the app uses `RuntimeDashboardStore` (the runtime seam,
// task 8.4), previews and tests use `InMemoryDashboardStore`.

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

/// A scripted store failure (`InMemoryDashboardStore.fail(with:)`).
public struct DashboardStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// The store the app uses: the runtime's dashboard seam (`AppRuntime+Dashboards`, ADR 0031 §1). While the runtime
/// is still starting, `ensureHome()` waits for it (as the Data tab does) rather than failing.
public struct RuntimeDashboardStore: DashboardStore {
    public let runtime: AppRuntime
    static let startPoll: Duration = .milliseconds(250)

    public init(runtime: AppRuntime) {
        self.runtime = runtime
    }

    public func ensureHome() async throws -> Dashboard {
        while true {
            do {
                return try await runtime.ensureHomeDashboard()
            } catch AppRuntimeError.notRunning {
                try await Task.sleep(for: Self.startPoll)
            }
        }
    }

    public func save(_ dashboard: Dashboard) async throws {
        try await runtime.saveDashboard(dashboard)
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
            throw DashboardStoreError(failure)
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
            throw DashboardStoreError(failure)
        }
        dashboards[dashboard.slug] = dashboard
        saves.append(dashboard)
    }
}
