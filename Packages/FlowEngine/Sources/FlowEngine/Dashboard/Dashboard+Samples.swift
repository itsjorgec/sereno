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
    /// average per room (bar, 8×4) and the hourly average per room (line, 12×6), laid out from row 0.
    /// Wave 1 uses a literal 7-day window; wave 2 replaces it with `:from`/`:to` (ADR 0031 §3).
    /// Add them with ``GridLayout/appending(_:to:columns:)``. `makeID` is called once per panel, in order.
    static func humidityPanels(
        source: HumiditySource = .userTable,
        makeID: () -> UUID = { UUID() }
    ) -> [Panel] {
        let queries = HumidityQueries(source: source)
        return [
            Panel(
                id: makeID(), title: "Average humidity, last 7 days", frame: GridFrame(x: 0, y: 0, width: 4, height: 4),
                options: .stat(StatOptions(unit: "%", decimals: 1)), sql: queries.average
            ),
            Panel(
                id: makeID(), title: "Humidity by room, last 7 days", frame: GridFrame(x: 4, y: 0, width: 8, height: 4),
                options: .bar(BarOptions(x: "room", y: "humidity")), sql: queries.byRoom
            ),
            Panel(
                id: makeID(), title: "Hourly humidity by room", frame: GridFrame(x: 0, y: 4, width: 12, height: 6),
                options: .line(LineOptions(x: "hour", series: ["humidity"])), sql: queries.hourly
            ),
        ]
    }
}

/// The SQL of the humidity sample panels (ADR 0032 §4). `StoreTimestamp` strings sort as text, hence the
/// `strftime` format with `%f` and `Z`; the log stores `value` as JSON text, hence `json_extract`, and
/// `kind = 'state'` leaves out reachability rows.
private struct HumidityQueries {
    let average: String
    let byRoom: String
    let hourly: String

    private static let window = "observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-7 days')"

    init(source: Dashboard.HumiditySource) {
        let window = Self.window
        switch source {
        case .userTable:
            average = "SELECT round(avg(value), 1) FROM user_humidity\nWHERE \(window);"
            byRoom = """
            SELECT room, round(avg(value), 1) AS humidity FROM user_humidity
            WHERE \(window) GROUP BY room ORDER BY room;
            """
            hourly = """
            SELECT strftime('%Y-%m-%dT%H:00:00Z', observed_at) AS hour, room, round(avg(value), 1) AS humidity
            FROM user_humidity WHERE \(window)
            GROUP BY hour, room ORDER BY hour;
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
            hourly = """
            SELECT strftime('%Y-%m-%dT%H:00:00Z', observed_at) AS hour, room,
              round(avg(json_extract(value, '$')), 1) AS humidity
            FROM builtin_device_events
            WHERE \(filter)
            GROUP BY hour, room ORDER BY hour;
            """
        }
    }
}
