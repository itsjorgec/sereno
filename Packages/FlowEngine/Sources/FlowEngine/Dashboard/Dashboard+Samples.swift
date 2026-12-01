// Dashboard+Samples — the humidity dogfood panels (ADR 0032 §4; D-63 "Add humidity panels") and the "Automation
// health" dashboard over the run views `builtin_flow_runs` / `builtin_flows` (ADR 0031 §3 note 2026-11-15), which the
// app seeds once beside Home (D-124).

import Foundation

public extension Dashboard {
    /// Where a humidity sample panel reads from (ADR 0032 §1, §4).
    enum HumiditySource: Sendable, Hashable, CaseIterable {
        /// `user_humidity`, written by the `humidity-history` sample Flow (ADR 0032 §1).
        case userTable
        /// `builtin_device_events`, the 30-day device log, for homes without the Flow (ADR 0030).
        case deviceLog
    }

    /// The three dogfood panels of ADR 0032 §4 over `source`: a whole-home average (stat, 4×4), the
    /// average per room (bar, 8×4) and the average per room over time (line, 12×6, one line per room: `series_by`
    /// `room`, D-120), laid out from row 0. They
    /// follow the dashboard's time range (D-119): `observed_at BETWEEN :from AND :to`, and the line groups by
    /// `:bucket_seconds` (DESIGN §14.10).
    /// Add them with ``GridLayout/appending(_:to:columns:)``. `makeID` is called once per panel, in order.
    static func humidityPanels(
        source: HumiditySource = .userTable,
        makeID: () -> UUID = { UUID() }
    ) -> [Panel] {
        let queries = HumidityQueries(source: source)
        return [
            Panel(
                id: makeID(), title: "Average humidity", frame: GridFrame(x: 0, y: 0, width: 4, height: 4),
                options: .stat(StatOptions(unit: "%", decimals: 1)), sql: queries.average
            ),
            Panel(
                id: makeID(), title: "Humidity by room", frame: GridFrame(x: 4, y: 0, width: 8, height: 4),
                options: .bar(BarOptions(x: "room", y: "humidity")), sql: queries.byRoom
            ),
            Panel(
                id: makeID(), title: "Humidity by room over time", frame: GridFrame(x: 0, y: 4, width: 12, height: 6),
                options: .line(LineOptions(x: "bucket", series: ["humidity"], seriesBy: "room")),
                sql: queries.overTime
            ),
        ]
    }
}

/// The SQL of the humidity sample panels (ADR 0032 §4, D-119). `:from` and `:to` are bound as `StoreTimestamp`
/// text, which sorts as text, so `BETWEEN` needs no conversion; the line averages each `:bucket_seconds` bucket and
/// labels it with the bucket's start. The log stores `value` as JSON text, hence `json_extract`, and
/// `kind = 'state'` leaves out reachability rows.
private struct HumidityQueries {
    let average: String
    let byRoom: String
    let overTime: String

    static let window = "observed_at BETWEEN :from AND :to"
    static let bucket = """
    strftime('%Y-%m-%dT%H:%M:%SZ', (unixepoch(observed_at) / :bucket_seconds) * :bucket_seconds,
      'unixepoch') AS bucket
    """
    static let grouping = "GROUP BY (strftime('%s', observed_at) / :bucket_seconds), room ORDER BY bucket;"

    init(source: Dashboard.HumiditySource) {
        let (window, bucket, grouping) = (Self.window, Self.bucket, Self.grouping)
        switch source {
        case .userTable:
            average = "SELECT round(avg(value), 1) FROM user_humidity\nWHERE \(window);"
            byRoom = """
            SELECT room, round(avg(value), 1) AS humidity FROM user_humidity
            WHERE \(window) GROUP BY room ORDER BY room;
            """
            overTime = """
            SELECT \(bucket), room, round(avg(value), 1) AS humidity
            FROM user_humidity WHERE \(window)
            \(grouping)
            """
        case .deviceLog:
            let filter = """
            capability = 'humidity' AND kind = 'state'
              AND \(window)
              AND (:home IS NULL OR home_id = :home)
            """
            average = """
            SELECT round(avg(json_extract(value, '$')), 1) FROM builtin_device_events
            WHERE \(filter);
            """
            byRoom = """
            SELECT room, round(avg(json_extract(value, '$')), 1) AS humidity, count(*) AS samples
            FROM builtin_device_events
            WHERE \(filter)
            GROUP BY room ORDER BY room;
            """
            overTime = """
            SELECT \(bucket), room,
              round(avg(json_extract(value, '$')), 1) AS humidity
            FROM builtin_device_events
            WHERE \(filter)
            \(grouping)
            """
        }
    }
}

public extension Dashboard {
    /// The slug of the "Automation health" dashboard the app seeds once beside Home (D-124).
    static let automationHealthSlug: Slug = "automation_health"
    /// Its name as seeded; the user may rename it.
    static let automationHealthName = "Automation health"

    /// The "Automation health" dashboard (D-124): ``automationHealthPanels(makeID:)`` with the range Last 7 days
    /// (`{"preset": "7d"}`, FlowFormat's `DashboardTimeRange`). It ships with the app as an ordinary dashboard, seeded
    /// once per database (the app's `DashboardStore.seedAutomationHealth()`); after that it is the user's to edit,
    /// rename or delete. `makeID` is called once for the dashboard, then once per panel, in order.
    static func automationHealth(makeID: () -> UUID = { UUID() }) -> Dashboard {
        Dashboard(
            id: makeID(),
            slug: automationHealthSlug,
            name: automationHealthName,
            description: "Failure rate, runs and durations by Flow, last failures and silent Flows",
            timeRange: .object(["preset": .string("7d")]),
            panels: automationHealthPanels(makeID: makeID)
        )
    }

    /// The five "Automation health" panels over `builtin_flow_runs` and `builtin_flows` (ADR 0031 §3 note
    /// 2026-11-15; D-124 layout), in declaration order: failure rate (stat, 4×4 at the top left), runs per day by Flow
    /// (bar, 6×6, second row left), run duration by Flow (line, 6×6, second row right), last failures (table, 12×6,
    /// the full third row) and Flows silent for a day (table, 8×4, top right). The first four follow the dashboard's
    /// time range (`started_at BETWEEN :from AND :to`); the two charts bucket by `:bucket_seconds`, the runs per day
    /// never finer than a day. "Flows silent for a day" is relative to now, not to the range, so its card shows "No
    /// time range". `makeID` is called once per panel, in order.
    static func automationHealthPanels(makeID: () -> UUID = { UUID() }) -> [Panel] {
        typealias SQL = AutomationHealthQueries
        return [
            Panel(
                id: makeID(), title: "Failure rate", frame: GridFrame(x: 0, y: 0, width: 4, height: 4),
                options: .stat(StatOptions(unit: "%", decimals: 1)), sql: SQL.failureRate
            ),
            Panel(
                id: makeID(), title: "Runs per day by Flow", frame: GridFrame(x: 0, y: 4, width: 6, height: 6),
                options: .bar(BarOptions(x: "day", y: "runs", seriesBy: "flow")), sql: SQL.runsPerDay
            ),
            Panel(
                id: makeID(), title: "Run duration by Flow", frame: GridFrame(x: 6, y: 4, width: 6, height: 6),
                options: .line(LineOptions(x: "bucket", series: ["duration_ms"], seriesBy: "flow")),
                sql: SQL.duration
            ),
            Panel(
                id: makeID(), title: "Last failures", frame: GridFrame(x: 0, y: 10, width: 12, height: 6),
                options: .table, sql: SQL.lastFailures
            ),
            Panel(
                id: makeID(), title: "Flows silent for a day", frame: GridFrame(x: 4, y: 0, width: 8, height: 4),
                options: .table, sql: SQL.silentFlows
            ),
        ]
    }
}

/// The SQL of the automation health panels. Run statuses are `running`, `succeeded`, `failed` and `aborted`
/// (`RunStatus`); the failure rate counts finished runs only. Buckets are UTC, labelled with their start, as the
/// humidity line's (DESIGN §14.10).
enum AutomationHealthQueries {
    /// The time range and the dashboard's home (ADR 0041 §7): `:home` is NULL on an All-homes dashboard.
    static let home = "(:home IS NULL OR home_id = :home)"
    static let window = "started_at BETWEEN :from AND :to AND \(home)"

    static let failureRate = """
    SELECT round(100.0 * sum(status = 'failed') / count(*), 1) AS failure_rate
    FROM builtin_flow_runs
    WHERE \(window) AND status <> 'running';
    """

    /// One bar per Flow per day; a span whose own bucket is coarser than a day (or a truncated result, through the
    /// ladder) groups by that instead.
    static let runsPerDay = """
    SELECT strftime('%Y-%m-%d', (unixepoch(started_at) / max(:bucket_seconds, 86400)) * max(:bucket_seconds, 86400),
      'unixepoch') AS day, flow_name AS flow, count(*) AS runs
    FROM builtin_flow_runs
    WHERE \(window)
    GROUP BY day, flow ORDER BY day, flow;
    """

    static let duration = """
    SELECT strftime('%Y-%m-%dT%H:%M:%SZ', (unixepoch(started_at) / :bucket_seconds) * :bucket_seconds,
      'unixepoch') AS bucket, flow_name AS flow, round(avg(duration_ms)) AS duration_ms
    FROM builtin_flow_runs
    WHERE \(window) AND duration_ms IS NOT NULL
    GROUP BY bucket, flow ORDER BY bucket;
    """

    static let lastFailures = """
    SELECT started_at, flow_name, failed_step, error_code, error_message
    FROM builtin_flow_runs
    WHERE status = 'failed' AND \(window)
    ORDER BY started_at DESC LIMIT 20;
    """

    /// Enabled Flows started only by a schedule whose newest run is missing or older than 24 hours.
    static let silentFlows = """
    SELECT name, last_run_at, last_run_status
    FROM builtin_flows
    WHERE enabled = 1 AND trigger_type = 'schedule' AND \(home)
      AND (last_run_at IS NULL OR last_run_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-1 day'))
    ORDER BY last_run_at, name;
    """
}
