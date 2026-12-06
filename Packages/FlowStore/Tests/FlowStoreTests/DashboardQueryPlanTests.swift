// DashboardQueryPlanTests — the six humidity sample panel queries (`Dashboard.humidityPanels`, user table and device
// log) planned and timed on generated data with the real migrations (task dash-perf, 2026-11-14): 100,000 device-log
// rows and 50,000 `user_humidity` rows over 90 days. Pins the plans (no full scan of `device_state_log` or the user
// table; the window is an index range) and keeps each query well inside the 2 s panel deadline. Run with
// `DASH_PERF_PRINT=1` to print the plans and the timings.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Dashboard sample queries: plans and timings", .serialized)
struct DashboardQueryPlanTests {
    static let rooms = ["Bathroom", "Bedroom", "Kitchen", "Living room", "Office"]
    static let end = Date(timeIntervalSince1970: 1_800_000_000)
    static let span: TimeInterval = 90 * 86400
    static let logRows = 100_000
    static let userRows = 50000

    private static var printing: Bool {
        ProcessInfo.processInfo.environment["DASH_PERF_PRINT"] != nil
    }

    /// The fixture: 10 devices (5 humidity sensors, one per room, and 5 lights), the log a mix of humidity,
    /// temperature, `on` and brightness `state` rows plus some reachability rows, evenly over 90 days.
    static func makeDatabase() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("humidity", columns: [
            DeclaredColumn(name: "observed_at", type: .datetime),
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "value", type: .number),
            DeclaredColumn(name: "device_id", type: .text),
        ])
        try await database.write { db in
            for (index, room) in rooms.enumerated() {
                for (prefix, type) in [("sensor", "sensor"), ("light", "lightbulb")] {
                    try db.execute(
                        sql: "INSERT INTO devices_cache (id, backend, name, room, type) VALUES (?, 'sim', ?, ?, ?)",
                        arguments: ["\(prefix)-\(index)", "\(room) \(prefix)", room, type]
                    )
                }
            }
            let capabilities = ["humidity", "temperature", "on", "brightness"]
            let log = try db.makeStatement(sql: """
            INSERT INTO device_state_log (device_id, capability, value, observed_at, kind) VALUES (?, ?, ?, ?, ?)
            """)
            for row in 0 ..< logRows {
                let at = end.addingTimeInterval(-span + span * Double(row) / Double(logRows))
                let capability = capabilities[row % capabilities.count]
                let device = capability == "humidity" || capability == "temperature"
                    ? "sensor-\(row % rooms.count)" : "light-\(row % rooms.count)"
                let kind = row % 50 == 0 ? "reachability" : "state"
                try log.execute(arguments: [
                    device, capability, "\(40 + row % 30)", StoreTimestamp.string(from: at), kind,
                ])
            }
            let user = try db.makeStatement(sql: """
            INSERT INTO user_humidity (data, created_at, updated_at)
            VALUES (json_object('observed_at', ?, 'room', ?, 'value', ?, 'device_id', ?), ?, ?)
            """)
            for row in 0 ..< userRows {
                let at = StoreTimestamp
                    .string(from: end.addingTimeInterval(-span + span * Double(row) / Double(userRows)))
                try user.execute(arguments: [
                    at, rooms[row % rooms.count], Double(40 + row % 30), "sensor-\(row % rooms.count)", at, at,
                ])
            }
            try db.execute(sql: "ANALYZE")
        }
        return database
    }

    struct Sample {
        var name: String
        var sql: String
    }

    static var samples: [Sample] {
        [Dashboard.HumiditySource.userTable, .deviceLog].flatMap { source in
            Dashboard.humidityPanels(source: source).map {
                Sample(name: "\(source == .userTable ? "user" : "log") · \($0.title)", sql: $0.sql)
            }
        }
    }

    struct Timing {
        var milliseconds: Double
        var rows: Int
        var truncated: Bool
    }

    static func parameters(days: Double) -> PanelQueryParameters {
        let from = end.addingTimeInterval(-days * 86400)
        return PanelQueryParameters(
            from: from, to: end, bucketSeconds: days <= 7 ? 1800 : days <= 30 ? 7200 : 21600
        )
    }

    static func plan(_ sql: String, parameters: PanelQueryParameters, in database: AppDatabase) async throws
        -> [String]
    {
        try await database.read { db in
            let statement = try db.makeStatement(sql: "EXPLAIN QUERY PLAN " + sql)
            let named = try UserTables.namedArguments(for: statement, parameters)
            try statement.setArguments(named.arguments)
            return try Row.fetchAll(statement).map { $0["detail"] as String }
        }
    }

    static func time(_ sql: String, parameters: PanelQueryParameters, in database: AppDatabase) async throws
        -> Timing
    {
        var best = Double.infinity
        var result: QueryResult?
        for _ in 0 ..< 3 {
            let started = ContinuousClock.now
            result = try await database.userTables.query(sql: sql, parameters: parameters, deadline: .seconds(2))
            best = min(best, (ContinuousClock.now - started).milliseconds)
        }
        return Timing(milliseconds: best, rows: result?.rows.count ?? 0, truncated: result?.isTruncated ?? false)
    }

    @Test("no sample query scans device_state_log or user_humidity in full; each is an index range on the window")
    func plans() async throws {
        let database = try await Self.makeDatabase()
        let parameters = Self.parameters(days: 90)
        for sample in Self.samples {
            let plan = try await Self.plan(sample.sql, parameters: parameters, in: database)
            if Self.printing {
                print("plan \(sample.name):\n  " + plan.joined(separator: "\n  "))
            }
            let scans = plan.filter { $0.hasPrefix("SCAN") && !$0.contains("USING") }
            #expect(
                !scans.contains { $0.contains("device_state_log") || $0.contains("user_humidity") },
                "\(sample.name): \(plan)"
            )
            #expect(plan.contains { $0.contains("observed_at") }, "\(sample.name) uses no observed_at index: \(plan)")
        }
    }

    @Test("each sample query runs well inside the 2 s deadline at 7, 30 and 90 days")
    func timings() async throws {
        let database = try await Self.makeDatabase()
        for days in [7.0, 30, 90] {
            let parameters = Self.parameters(days: days)
            for sample in Self.samples {
                let timing = try await Self.time(sample.sql, parameters: parameters, in: database)
                if Self.printing {
                    print(String(
                        format: "time %3.0f d %-45@ %7.1f ms  %4d rows%@", days, sample.name, timing.milliseconds,
                        timing.rows, timing.truncated ? " (truncated)" : ""
                    ))
                }
                // Generous: on the M-series Mac these run in tens of milliseconds (PerfBudget scales the bound on CI).
                #expect(
                    timing.milliseconds < 1000 * Double(PerfBudget.scale),
                    "\(sample.name) at \(days) d: \(timing.milliseconds) ms"
                )
            }
        }
    }
}

private extension Duration {
    var milliseconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) * 1000 + Double(attoseconds) / 1e15
    }
}
