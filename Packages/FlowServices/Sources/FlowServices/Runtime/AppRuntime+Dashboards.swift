// AppRuntime+Dashboards — the seam the Dashboards section calls (ADR 0031 §1, §3, §6; ADR 0027 §3).
//
// FlowUI reaches dashboards only through these members: list, load, save, delete and the wave-1 "Home"
// dashboard (D-63); one panel query under the panel deadline; and the refresh signals panels listen to.
// The typed model is FlowEngine's `Dashboard`; FlowStore keeps rows (`DashboardRecord`) whose `definition`
// is JSON text, decoded and encoded here.

import FlowEngine
import FlowStore
import Foundation

/// One row of the dashboard list: enough for a picker without decoding every panel's SQL into the UI.
public struct DashboardSummary: Identifiable, Sendable, Hashable {
    public var id: Slug {
        slug
    }

    public var slug: Slug
    public var name: String
    public var description: String?
    /// Panels in the stored definition; 0 when the definition cannot be decoded (``loadDashboard(slug:)``
    /// then throws ``DashboardRuntimeError/corruptDefinition(slug:detail:)``).
    public var panelCount: Int
    public var updatedAt: Date

    public init(slug: Slug, name: String, description: String?, panelCount: Int, updatedAt: Date) {
        self.slug = slug
        self.name = name
        self.description = description
        self.panelCount = panelCount
        self.updatedAt = updatedAt
    }
}

/// A stored dashboard the runtime could not turn back into a ``Dashboard``.
public enum DashboardRuntimeError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The row with `slug` has an id that is not a UUID or a `definition` that does not decode.
    case corruptDefinition(slug: String, detail: String)

    public var description: String {
        switch self {
        case let .corruptDefinition(slug, detail): "The dashboard “\(slug)” could not be read: \(detail)"
        }
    }
}

/// Why a dashboard's panels should re-run their queries (ADR 0031 §6).
public enum DashboardRefreshSignal: Sendable, Hashable {
    /// The device log changed (a flush appended rows or a prune deleted some): panels whose
    /// `QueryResult.tablesRead` include `device_state_log` or `builtin_device_events` refresh (coalesced ≥ 1 s
    /// by the caller).
    case deviceLog(DeviceLogFlush)
    /// A Store action wrote to the user table `table` (user-facing name, not `user_<table>`).
    ///
    /// Reserved for wave 2, task 8.18 (`RuntimeEvent.executionFinished` of a Store action): declared now so
    /// callers switch over it exhaustively, never emitted yet.
    case storeWrite(table: String)
}

public extension AppRuntime {
    /// Every stored dashboard, by name then slug. A row whose slug no longer matches the slug grammar is
    /// left out (it cannot be loaded either); one whose definition does not decode is listed with 0 panels.
    func dashboards() async throws -> [DashboardSummary] {
        let records = try await dashboardRepository().list()
        return records.compactMap { record in
            guard let slug = Slug(rawValue: record.slug) else {
                Self.logger.error("dashboard row skipped: slug does not match the grammar")
                return nil
            }
            let panelCount = (try? Self.decodeDefinition(record.definition).panels.count) ?? 0
            return DashboardSummary(
                slug: slug, name: record.name, description: record.description,
                panelCount: panelCount, updatedAt: record.updatedAt
            )
        }
    }

    /// The dashboard with `slug`, or `nil` when there is none.
    ///
    /// - Throws: ``DashboardRuntimeError/corruptDefinition(slug:detail:)`` when the row cannot be decoded;
    ///   ``AppRuntimeError/notRunning`` while stopped.
    func loadDashboard(slug: Slug) async throws -> Dashboard? {
        guard let record = try await dashboardRepository().load(slug: slug.rawValue) else { return nil }
        return try Self.dashboard(from: record, slug: slug)
    }

    /// Inserts or updates `dashboard` by its id. The stored `created_at` of an existing row is kept;
    /// `updated_at` becomes the runtime clock's now.
    ///
    /// - Throws: `DashboardRepositoryError.slugTaken` when another dashboard has the slug.
    func saveDashboard(_ dashboard: Dashboard) async throws {
        let repository = try dashboardRepository()
        let now = await clock.now
        let record = try DashboardRecord(
            id: dashboard.id.uuidString,
            slug: dashboard.slug.rawValue,
            name: dashboard.name,
            description: dashboard.description,
            definition: Self.encodeDefinition(dashboard.definition),
            createdAt: now,
            updatedAt: now
        )
        try await repository.save(record, at: now)
    }

    /// Deletes the dashboard with `slug`; returns whether one existed.
    @discardableResult
    func deleteDashboard(slug: Slug) async throws -> Bool {
        try await dashboardRepository().delete(slug: slug.rawValue)
    }

    /// The wave-1 "Home" dashboard (D-63), created empty the first time the Dashboards section shows.
    /// Idempotent; two concurrent first calls end with one row (the loser of the insert race reloads).
    @discardableResult
    func ensureHomeDashboard() async throws -> Dashboard {
        if let home = try await loadDashboard(slug: Dashboard.homeSlug) {
            return home
        }
        let home = Dashboard.makeHome()
        do {
            try await saveDashboard(home)
        } catch DashboardRepositoryError.slugTaken {
            if let stored = try await loadDashboard(slug: Dashboard.homeSlug) {
                return stored
            }
            throw DashboardRepositoryError.slugTaken(Dashboard.homeSlug.rawValue)
        }
        return home
    }

    /// Runs `panel.sql` exactly as typed through the query-mode contract (ADR 0031 §3): one read-only
    /// statement, the user-table and built-in-view allowlist, the 1000-row cap and `deadline`.
    ///
    /// - Parameter deadline: ``Dashboard/panelDeadline`` (2 s); tests pass a shorter one.
    /// - Throws: `QueryError` (kinds `notReadOnly`, `forbiddenTable`, `timedOut`, …) for the panel to show;
    ///   ``AppRuntimeError/notRunning`` while stopped.
    func runPanelQuery(_ panel: Panel, deadline: Duration = Dashboard.panelDeadline) async throws -> QueryResult {
        guard let tables = userTables else { throw AppRuntimeError.notRunning }
        return try await tables.query(
            sql: panel.sql, arguments: [], limit: UserTables.defaultQueryLimit, deadline: deadline
        )
    }

    /// The refresh signals for dashboard panels (ADR 0031 §6). Today only ``DashboardRefreshSignal/deviceLog(_:)``,
    /// passed through from ``deviceLogFlushes()``; it can be subscribed before `start()` and ends when the
    /// caller stops iterating.
    nonisolated func dashboardRefreshSignals() -> AsyncStream<DashboardRefreshSignal> {
        let flushes = deviceLogFlushes()
        return AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            let task = Task {
                for await flush in flushes {
                    continuation.yield(.deviceLog(flush))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension AppRuntime {
    private func dashboardRepository() throws -> DashboardRepository {
        guard let system else { throw AppRuntimeError.notRunning }
        return DashboardRepository(database: system.database)
    }

    /// The FlowEngine/FlowFormat encoder conventions: sorted keys, slashes unescaped (compact, as stored).
    static func encodeDefinition(_ definition: Dashboard.Definition) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // JSONEncoder writes UTF-8, so the fallback is unreachable; "" would fail `json_valid` rather than store junk.
        return try String(bytes: encoder.encode(definition), encoding: .utf8) ?? ""
    }

    static func decodeDefinition(_ text: String) throws -> Dashboard.Definition {
        try JSONDecoder().decode(Dashboard.Definition.self, from: Data(text.utf8))
    }

    static func dashboard(from record: DashboardRecord, slug: Slug) throws -> Dashboard {
        guard let id = UUID(uuidString: record.id) else {
            throw DashboardRuntimeError.corruptDefinition(slug: record.slug, detail: "its id is not a UUID.")
        }
        let definition: Dashboard.Definition
        do {
            definition = try decodeDefinition(record.definition)
        } catch {
            throw DashboardRuntimeError.corruptDefinition(slug: record.slug, detail: Self.describe(error))
        }
        return Dashboard(
            id: id, slug: slug, name: record.name, description: record.description, definition: definition
        )
    }

    /// A short reason for a decoding failure: the coding path and the decoder's own sentence.
    private static func describe(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return String(describing: error) }
        let context: DecodingError.Context? = switch error {
        case let .dataCorrupted(context), let .keyNotFound(_, context), let .typeMismatch(_, context),
             let .valueNotFound(_, context):
            context
        @unknown default:
            nil
        }
        guard let context else { return "the definition does not decode." }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        return path.isEmpty ? context.debugDescription : "\(path): \(context.debugDescription)"
    }
}
