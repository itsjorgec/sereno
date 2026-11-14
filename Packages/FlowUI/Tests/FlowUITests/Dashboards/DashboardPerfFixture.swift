// DashboardPerfFixture — generated results and an eight-panel dashboard for the dash-perf measurements
// (`DashboardPerfTests`, `DashboardInvalidationTests`): humidity per room over time as the sample "over time" query
// returns it (`bucket` datetime, `room` text, `humidity` number, ordered by bucket), a by-room bar, a stat and a
// 1,000-row table. `DASH_PERF_PRINT=1` prints every measurement.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation

enum DashboardPerfFixture {
    static let rooms = ["Bathroom", "Bedroom", "Kitchen", "Living room", "Office", "Hall", "Attic", "Garage"]
    static let end = Date(timeIntervalSince1970: 1_800_000_000)

    static var printing: Bool {
        ProcessInfo.processInfo.environment["DASH_PERF_PRINT"] != nil
    }

    static func report(_ line: String) {
        if printing {
            print("dash-perf:", line)
        }
    }

    /// `buckets` × `roomCount` rows, `bucketSeconds` apart, ending at ``end``.
    static func lineResult(
        buckets: Int, roomCount: Int = 5, bucketSeconds: Int = 1800, tables: Set<String> = ["user_humidity"]
    ) -> QueryResult {
        var rows: [[JSONValue]] = []
        rows.reserveCapacity(buckets * roomCount)
        for bucket in 0 ..< buckets {
            let at = end.addingTimeInterval(-Double((buckets - bucket) * bucketSeconds))
            let stamp = JSONValue.string(StoreTimestamp.string(from: at))
            for room in 0 ..< roomCount {
                rows.append([stamp, .string(rooms[room % rooms.count]), .number(Double(40 + (bucket + room) % 25))])
            }
        }
        return QueryResult(
            columns: [
                .init(name: "bucket", type: .datetime), .init(name: "room", type: .text),
                .init(name: "humidity", type: .number),
            ],
            rows: rows, isTruncated: false, duration: .zero, tablesRead: tables
        )
    }

    static func barResult() -> QueryResult {
        QueryResult(
            columns: [.init(name: "room", type: .text), .init(name: "humidity", type: .number)],
            rows: rooms.prefix(5).enumerated().map { [.string($1), .number(Double(40 + $0))] },
            isTruncated: false, duration: .zero, tablesRead: ["user_humidity"]
        )
    }

    static func statResult() -> QueryResult {
        QueryResult(
            columns: [.init(name: "avg", type: .number)], rows: [[.number(48.2)]], isTruncated: false,
            duration: .zero, tablesRead: ["user_humidity"]
        )
    }

    static func tableResult(rows count: Int = 1000) -> QueryResult {
        QueryResult(
            columns: [
                .init(name: "observed_at", type: .datetime), .init(name: "room", type: .text),
                .init(name: "value", type: .number),
            ],
            rows: (0 ..< count).map { row in
                [
                    .string(StoreTimestamp.string(from: end.addingTimeInterval(-Double(row) * 60))),
                    .string(rooms[row % 5]), .number(Double((row * 7919) % 1000) / 10),
                ]
            },
            isTruncated: false, duration: .zero, tablesRead: ["user_humidity"]
        )
    }

    /// The line options of the humidity sample.
    static let lineOptions = PanelOptions.line(LineOptions(x: "bucket", series: ["humidity"], seriesBy: "room"))

    /// Eight panels on the 12-column grid: two stats, two bars, three lines (200 buckets × 5 rooms = 1,000 rows,
    /// the row cap) and one 1,000-row table. Manual refresh, so no timer runs during a measurement.
    static func panels() -> [Panel] {
        func panel(_ title: String, _ frame: GridFrame, _ options: PanelOptions) -> Panel {
            Panel(title: title, frame: frame, options: options, sql: "-- \(title)", refreshSeconds: nil)
        }
        return [
            panel("stat-1", GridFrame(x: 0, y: 0, width: 3, height: 3), .stat(StatOptions(unit: "%", decimals: 1))),
            panel("stat-2", GridFrame(x: 3, y: 0, width: 3, height: 3), .stat(StatOptions(unit: "%", decimals: 1))),
            panel("bar-1", GridFrame(x: 6, y: 0, width: 3, height: 3), .bar(BarOptions(x: "room", y: "humidity"))),
            panel("bar-2", GridFrame(x: 9, y: 0, width: 3, height: 3), .bar(BarOptions(x: "room", y: "humidity"))),
            panel("line-1", GridFrame(x: 0, y: 3, width: 6, height: 4), lineOptions),
            panel("line-2", GridFrame(x: 6, y: 3, width: 6, height: 4), lineOptions),
            panel("line-3", GridFrame(x: 0, y: 7, width: 6, height: 4), lineOptions),
            panel("table-1", GridFrame(x: 6, y: 7, width: 6, height: 4), .table),
        ]
    }

    /// Eight line panels over the device log (`builtin_device_events`), as a dashboard of humidity and temperature
    /// per room over time: every one refreshes on a device-log flush.
    static func logLinePanels() -> [Panel] {
        (0 ..< 8).map { index in
            Panel(
                title: "log-line-\(index)",
                frame: GridFrame(x: index.isMultiple(of: 2) ? 0 : 6, y: index / 2 * 3, width: 6, height: 3),
                options: lineOptions, sql: "-- log-line-\(index)", refreshSeconds: nil
            )
        }
    }

    static func result(forSQL sql: String) -> QueryResult {
        if sql.contains("log-line") {
            lineResult(buckets: 200, tables: ["builtin_device_events", "device_state_log", "devices_cache"])
        } else if sql.contains("stat") {
            statResult()
        } else if sql.contains("bar") {
            barResult()
        } else if sql.contains("line") {
            lineResult(buckets: 200)
        } else {
            tableResult()
        }
    }

    /// A panel query that answers the fixture result for the panel after `delay`, recording the most queries
    /// in flight at once. Built in a nonisolated function (see `DashboardModel.emptyQuery`).
    nonisolated static func query(delay: Duration, tracker: InFlightTracker) -> PanelRunner.Query {
        let results = Dictionary(
            uniqueKeysWithValues: (panels() + logLinePanels()).map { ($0.sql, result(forSQL: $0.sql)) }
        )
        return { panel, _, _ in
            await tracker.begin()
            try? await Task.sleep(for: delay)
            await tracker.end()
            return results[panel.sql] ?? statResult()
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        let (seconds, attoseconds) = duration.components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }

    /// The fastest of `runs` timings of `body`, in milliseconds.
    static func best(of runs: Int = 5, _ body: () -> Void) -> Double {
        var best = Double.infinity
        for _ in 0 ..< runs {
            let started = ContinuousClock.now
            body()
            best = min(best, milliseconds(ContinuousClock.now - started))
        }
        return best
    }
}

actor InFlightTracker {
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private(set) var started = 0

    func begin() {
        started += 1
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
    }

    func end() {
        inFlight -= 1
    }

    func reset() {
        maxInFlight = inFlight
        started = 0
    }
}
