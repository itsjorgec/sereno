// Dashboard+Samples — the humidity dogfood panels (ADR 0032 §4; D-63 "Add humidity panels").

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
            let filter = "capability = 'humidity' AND kind = 'state'\n  AND \(window)"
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
