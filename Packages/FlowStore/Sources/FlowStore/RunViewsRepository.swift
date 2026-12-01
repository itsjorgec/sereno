// RunViewsRepository — typed reads of the run views `builtin_flows` and `builtin_flow_runs` (migration v010) for
// the MCP server's `list_flows` and `list_runs` tools (ADR 0039 §4). Every filter is a bound parameter; no caller
// text is ever spliced into the SQL.
import FlowEngine
import Foundation
import GRDB

/// One row of `builtin_flows`: a Flow with its health over the last 24 hours (ADR 0031 §3 note 2026-11-15).
public struct FlowHealthRow: Sendable, Hashable {
    public var id: String
    public var slug: String
    public var name: String
    public var enabled: Bool
    public var version: Int
    /// `device_event`, `schedule`, `webhook`, `mixed`, or `nil` without a trigger.
    public var triggerType: String?
    /// The newest run's `started_at`, ISO-8601 UTC as stored.
    public var lastRunAt: String?
    public var lastRunStatus: String?
    public var runs24h: Int
    public var failures24h: Int
}

/// One row of `builtin_flow_runs` (ADR 0031 §3 note 2026-11-15). Timestamps are ISO-8601 UTC text as stored.
public struct FlowRunRow: Sendable, Hashable {
    public var id: String
    public var flowID: String
    public var flowSlug: String?
    public var flowName: String?
    public var triggerSlug: String?
    public var triggerType: String?
    public var status: String
    public var startedAt: String
    public var finishedAt: String?
    public var durationMs: Int?
    public var errorCode: String?
    public var errorMessage: String?
    public var errorAction: String?
    public var steps: Int
    public var retries: Int
    public var failedStep: String?
}

/// Reads the run views with bound parameters (ADR 0039 §4 tools 2 and 6).
public struct RunViewsRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    /// Every row of `builtin_flows`, sorted by name (then slug, so equal names keep a stable order).
    public func flows() async throws -> [FlowHealthRow] {
        try await database.read { db in
            try Row.fetchAll(db, sql: """
            SELECT id, slug, name, enabled, version, trigger_type, last_run_at, last_run_status, runs_24h,
                failures_24h
            FROM builtin_flows ORDER BY name, slug
            """).map(Self.flowRow)
        }
    }

    /// Rows of `builtin_flow_runs`, newest first (`started_at DESC, id DESC`).
    ///
    /// - Parameters:
    ///   - flowSlug: only runs of the Flow with this slug.
    ///   - status: only runs with this status (`running`, `succeeded`, `failed`, `aborted`).
    ///   - before: only runs whose `started_at` text sorts strictly before this ISO-8601 UTC text.
    ///   - home: only runs of Flows owned by this home (the view's `home_id`, ADR 0041 §7); `nil` for every Flow.
    ///   - limit: at most this many rows (at least 0).
    public func runs(
        flowSlug: String? = nil, status: String? = nil, before: String? = nil, home: HomeID? = nil, limit: Int
    ) async throws -> [FlowRunRow] {
        var conditions: [String] = []
        var arguments: StatementArguments = []
        if let home {
            conditions.append("home_id = ?")
            arguments += [home.rawValue]
        }
        if let flowSlug {
            conditions.append("flow_slug = ?")
            arguments += [flowSlug]
        }
        if let status {
            conditions.append("status = ?")
            arguments += [status]
        }
        if let before {
            conditions.append("started_at < ?")
            arguments += [before]
        }
        arguments += [max(0, limit)]
        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        let sql = """
        SELECT id, flow_id, flow_slug, flow_name, trigger_slug, trigger_type, status, started_at, finished_at,
            duration_ms, error_code, error_message, error_action, steps, retries, failed_step
        FROM builtin_flow_runs \(filter) ORDER BY started_at DESC, id DESC LIMIT ?
        """
        let bound = arguments
        return try await database.read { db in
            try Row.fetchAll(db, sql: sql, arguments: bound).map(Self.runRow)
        }
    }

    private static func flowRow(_ row: Row) -> FlowHealthRow {
        FlowHealthRow(
            id: row["id"],
            slug: row["slug"],
            name: row["name"],
            enabled: (row["enabled"] as Int?) == 1,
            version: row["version"] ?? 1,
            triggerType: row["trigger_type"],
            lastRunAt: row["last_run_at"],
            lastRunStatus: row["last_run_status"],
            runs24h: row["runs_24h"] ?? 0,
            failures24h: row["failures_24h"] ?? 0
        )
    }

    private static func runRow(_ row: Row) -> FlowRunRow {
        FlowRunRow(
            id: row["id"],
            flowID: row["flow_id"],
            flowSlug: row["flow_slug"],
            flowName: row["flow_name"],
            triggerSlug: row["trigger_slug"],
            triggerType: row["trigger_type"],
            status: row["status"],
            startedAt: row["started_at"],
            finishedAt: row["finished_at"],
            durationMs: row["duration_ms"],
            errorCode: row["error_code"],
            errorMessage: row["error_message"],
            errorAction: row["error_action"],
            steps: row["steps"] ?? 0,
            retries: row["retries"] ?? 0,
            failedStep: row["failed_step"]
        )
    }
}
