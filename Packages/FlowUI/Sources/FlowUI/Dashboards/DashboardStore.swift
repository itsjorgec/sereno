// DashboardStore — where the Dashboards section lists, loads and saves dashboards (ADR 0031 §1, §5; D-72). The
// section models and `DashboardDocument` see only this protocol: the app uses `RuntimeDashboardStore` (the runtime
// seam, task 8.4), previews and tests use `InMemoryDashboardStore`.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

/// Lists, loads and saves dashboards for the Dashboards section (ADR 0031 §1).
public protocol DashboardStore: Sendable {
    /// The "Home" dashboard (`home`), created and saved on the first call so the list is not empty on day one.
    func ensureHome() async throws -> Dashboard
    /// Seeds the "Automation health" dashboard (`Dashboard.automationHealth()`, D-124) once per database: when the
    /// seed flag (`SettingsKey.automationHealthSeeded`) is not set, saves it unless a dashboard already has its slug,
    /// then sets the flag. A deleted or renamed copy is never recreated. Returns whether it saved one.
    @discardableResult
    func seedAutomationHealth() async throws -> Bool
    /// Every stored dashboard as a list row (D-72).
    func list() async throws -> [DashboardSummary]
    /// The dashboard with `slug`, or `nil`.
    func load(slug: Slug) async throws -> Dashboard?
    /// Saves `dashboard` by id (one write transaction, ADR 0031 §1).
    ///
    /// - Throws: `DashboardRepositoryError.slugTaken` when another dashboard has its slug.
    func save(_ dashboard: Dashboard) async throws
    /// Deletes the dashboard with `slug`.
    func delete(slug: Slug) async throws
}

/// A scripted store failure (`InMemoryDashboardStore.fail(with:)`).
public struct DashboardStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// The store the app uses: the runtime's dashboard seam (`AppRuntime+Dashboards`, ADR 0031 §1). While the runtime
/// is still starting, every call waits for it (as the Data tab does) rather than failing.
public struct RuntimeDashboardStore: DashboardStore {
    public let runtime: AppRuntime
    static let startPoll: Duration = .milliseconds(250)

    public init(runtime: AppRuntime) {
        self.runtime = runtime
    }

    public func ensureHome() async throws -> Dashboard {
        try await whenRunning { try await $0.ensureHomeDashboard() }
    }

    /// The flag lives in the database's `settings`, so it follows the database (a restored backup included), not
    /// the Mac. The slug check reads the list, which skips a row it cannot decode instead of throwing.
    public func seedAutomationHealth() async throws -> Bool {
        try await whenRunning { runtime in
            if try await runtime.setting(SettingsKey.automationHealthSeeded)?.boolValue == true {
                return false
            }
            var seeded = false
            let slugs = try await runtime.dashboards().map(\.slug)
            if !slugs.contains(Dashboard.automationHealthSlug) {
                do {
                    try await runtime.saveDashboard(Dashboard.automationHealth())
                    seeded = true
                } catch DashboardRepositoryError.slugTaken {
                    // A concurrent seed won the insert; the dashboard exists either way.
                }
            }
            try await runtime.setSetting(SettingsKey.automationHealthSeeded, to: .bool(true))
            return seeded
        }
    }

    public func list() async throws -> [DashboardSummary] {
        try await whenRunning { try await $0.dashboards() }
    }

    public func load(slug: Slug) async throws -> Dashboard? {
        try await whenRunning { try await $0.loadDashboard(slug: slug) }
    }

    public func save(_ dashboard: Dashboard) async throws {
        try await whenRunning { try await $0.saveDashboard(dashboard) }
    }

    public func delete(slug: Slug) async throws {
        _ = try await whenRunning { try await $0.deleteDashboard(slug: slug) }
    }

    /// Runs `body`, retrying every `startPoll` while the runtime is not running yet (cancellation ends the wait).
    private func whenRunning<T: Sendable>(
        _ body: @Sendable (AppRuntime) async throws -> T
    ) async throws -> T {
        while true {
            do {
                return try await body(runtime)
            } catch AppRuntimeError.notRunning {
                try await Task.sleep(for: Self.startPoll)
            }
        }
    }
}

/// A store in memory, for previews and tests. Counts how often it created Home and saved; like the runtime it
/// refuses a slug another dashboard already has. Its Automation health seed flag starts set unless the test asks
/// for a fresh database (`automationHealthSeeded: false`), so other tests see only the dashboards they pass.
public actor InMemoryDashboardStore: DashboardStore {
    public private(set) var dashboards: [Slug: Dashboard]
    public private(set) var homeCreations = 0
    public private(set) var saves: [Dashboard] = []
    /// The stand-in for `SettingsKey.automationHealthSeeded`.
    public private(set) var automationHealthSeeded: Bool
    private var updatedAt: [Slug: Date] = [:]
    private var tick = 0
    private var failure: String?

    public init(dashboards: [Dashboard] = [], automationHealthSeeded: Bool = true) {
        self.automationHealthSeeded = automationHealthSeeded
        self.dashboards = Dictionary(dashboards.map { ($0.slug, $0) }, uniquingKeysWith: { _, last in last })
        for slug in self.dashboards.keys {
            updatedAt[slug] = Self.epoch
        }
    }

    /// The clock the store stamps saves with: one second per save after 2026-01-01, so ordering is stable.
    static let epoch = Date(timeIntervalSince1970: 1_767_225_600)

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
        stamp(home.slug)
        homeCreations += 1
        return home
    }

    public func seedAutomationHealth() async throws -> Bool {
        if let failure {
            throw DashboardStoreError(failure)
        }
        guard !automationHealthSeeded else { return false }
        var seeded = false
        if dashboards[Dashboard.automationHealthSlug] == nil {
            let dashboard = Dashboard.automationHealth()
            dashboards[dashboard.slug] = dashboard
            stamp(dashboard.slug)
            seeded = true
        }
        automationHealthSeeded = true
        return seeded
    }

    public func list() async throws -> [DashboardSummary] {
        if let failure {
            throw DashboardStoreError(failure)
        }
        return dashboards.values
            .map { dashboard in
                DashboardSummary(
                    slug: dashboard.slug, name: dashboard.name, description: dashboard.description,
                    panelCount: dashboard.panels.count, updatedAt: updatedAt[dashboard.slug] ?? Self.epoch
                )
            }
            .sorted { ($0.name, $0.slug) < ($1.name, $1.slug) }
    }

    public func load(slug: Slug) async throws -> Dashboard? {
        if let failure {
            throw DashboardStoreError(failure)
        }
        return dashboards[slug]
    }

    public func save(_ dashboard: Dashboard) async throws {
        if let failure {
            throw DashboardStoreError(failure)
        }
        if let other = dashboards[dashboard.slug], other.id != dashboard.id {
            throw DashboardRepositoryError.slugTaken(dashboard.slug.rawValue)
        }
        // A save by id may change the slug: drop the row under the old one.
        if let old = dashboards.first(where: { $0.value.id == dashboard.id && $0.key != dashboard.slug })?.key {
            dashboards[old] = nil
            updatedAt[old] = nil
        }
        dashboards[dashboard.slug] = dashboard
        stamp(dashboard.slug)
        saves.append(dashboard)
    }

    public func delete(slug: Slug) async throws {
        if let failure {
            throw DashboardStoreError(failure)
        }
        dashboards[slug] = nil
        updatedAt[slug] = nil
    }

    private func stamp(_ slug: Slug) {
        tick += 1
        updatedAt[slug] = Self.epoch.addingTimeInterval(TimeInterval(tick))
    }
}
