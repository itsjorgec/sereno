// AutomationHealthQueryTests — the five "Automation health" sample panels (`Dashboard.automationHealthPanels`) and
// plain reads of the run views, executed, planned and timed on generated history with the real migrations
// (ADR 0031 §3 note 2026-11-15): 12 Flows, 50,000 runs over 90 days ending now, 5 executions each (250,000 rows).
// Every sample must return rows and stay well inside the 2 s panel deadline. Run with `DASH_PERF_PRINT=1` to print
// the plans and the timings.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Automation health samples: rows, plans and timings", .serialized)
struct AutomationHealthQueryTests {
    static let flows = 12
    static let runs = 50000
    static let executionsPerRun = 5
    static let span: TimeInterval = 90 * 86400

    private static var printing: Bool {
        ProcessInfo.processInfo.environment["DASH_PERF_PRINT"] != nil
    }

    /// Flow `n` has a trigger (schedule for even `n`, device event for odd, so half are schedule Flows) and four
    /// more actions. Runs spread evenly over 90 days up to `end`, except that Flow 0 (a schedule) stops 3 days before
    /// `end` and Flow 10 never runs, so "Flows silent for a day" has rows. Every 20th run fails at its third step
    /// after a retry; the newest run of each Flow may still be running.
    static func makeDatabase(end: Date) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            let created = StoreTimestamp.string(from: end.addingTimeInterval(-span - 86400))
            for flow in 0 ..< flows {
                try db.execute(
                    sql: "INSERT INTO flows (id, slug, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?)",
                    arguments: ["f-\(flow)", "flow-\(flow)", "Flow \(flow)", created, created]
                )
                for step in 0 ..< executionsPerRun {
                    let type = step == 0 ? (flow.isMultiple(of: 2) ? "schedule" : "device_event") : "transform"
                    try db.execute(
                        sql: "INSERT INTO actions (id, flow_id, slug, type, name) VALUES (?, ?, ?, ?, ?)",
                        arguments: ["a-\(flow)-\(step)", "f-\(flow)", "step_\(step)", type, "Step \(step)"]
                    )
                }
            }
            let run = try db.makeStatement(sql: """
            INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at, error)
            VALUES (?, ?, 1, ?, ?, ?, ?, ?)
            """)
            let execution = try db.makeStatement(sql: """
            INSERT INTO action_executions (id, run_id, action_id, action_slug, status, input, output, started_at,
                finished_at, attempt) VALUES (?, ?, ?, ?, ?, '{"value":1}', '{"ok":true}', ?, ?, ?)
            """)
            let active = Array(0 ..< flows).filter { $0 != 10 }
            for index in 0 ..< runs {
                var flow = active[index % active.count]
                var started = end.addingTimeInterval(-span + span * Double(index) / Double(runs))
                if flow == 0, started > end.addingTimeInterval(-3 * 86400) {
                    flow = 2
                    started = started.addingTimeInterval(-1)
                }
                let fails = index.isMultiple(of: 20)
                let duration = 0.2 + Double(index % 7) * 0.1
                let finished = started.addingTimeInterval(duration)
                try run.execute(arguments: [
                    "r-\(index)", "f-\(flow)", "a-\(flow)-0", fails ? "failed" : "succeeded",
                    StoreTimestamp.string(from: started), StoreTimestamp.string(from: finished),
                    fails ? #"{"code":"http_status","message":"The server answered 503.","action":"step_2"}"# : nil,
                ])
                for step in 0 ..< executionsPerRun {
                    let at = started.addingTimeInterval(Double(step) * duration / Double(executionsPerRun))
                    let failed = fails && step == 2
                    try execution.execute(arguments: [
                        "e-\(index)-\(step)", "r-\(index)", "a-\(flow)-\(step)", "step_\(step)",
                        failed ? "failed" : "succeeded", StoreTimestamp.string(from: at),
                        StoreTimestamp.string(from: at.addingTimeInterval(0.01)), failed ? 2 : 1,
                    ])
                    if failed {
                        break
                    }
                }
            }
            try db.execute(sql: "ANALYZE")
        }
        return database
    }

    struct Timing {
        var milliseconds: Double
        var result: QueryResult
    }

    static func parameters(days: Double, end: Date) -> PanelQueryParameters {
        PanelQueryParameters(
            from: end.addingTimeInterval(-days * 86400), to: end,
            bucketSeconds: days <= 7 ? 1800 : days <= 30 ? 7200 : 21600
        )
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
        return try Timing(milliseconds: best, result: #require(result))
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

    /// The samples, then whole-view reads a Data page or a hand-written panel makes.
    static var statements: [(name: String, sql: String)] {
        Dashboard.automationHealthPanels().map { ($0.title, $0.sql) } + [
            ("page of builtin_flow_runs", "SELECT * FROM builtin_flow_runs ORDER BY started_at DESC LIMIT 100"),
            ("count of builtin_flow_runs", "SELECT count(*) FROM builtin_flow_runs"),
            ("all of builtin_flows", "SELECT * FROM builtin_flows ORDER BY name"),
        ]
    }

    @Test("every sample returns rows, each panel's shape, and all run inside the deadline at 7, 30 and 90 days")
    func samplesAndTimings() async throws {
        let end = Date()
        let database = try await Self.makeDatabase(end: end)
        let panels = Dashboard.automationHealthPanels()
        for days in [7.0, 30, 90] {
            let parameters = Self.parameters(days: days, end: end)
            for (name, sql) in Self.statements {
                let timing = try await Self.time(sql, parameters: parameters, in: database)
                if Self.printing {
                    print(String(
                        format: "time %3.0f d %-28@ %7.1f ms  %4d rows%@", days, name, timing.milliseconds,
                        timing.result.rows.count, timing.result.isTruncated ? " (truncated)" : ""
                    ))
                }
                #expect(!timing.result.rows.isEmpty, "\(name) at \(days) d returned no rows")
                // Generous: on the M-series Mac these run in tens of milliseconds (PerfBudget scales the bound on CI).
                #expect(
                    timing.milliseconds < 1000 * Double(PerfBudget.scale),
                    "\(name) at \(days) d: \(timing.milliseconds) ms"
                )
            }
        }
        let parameters = Self.parameters(days: 30, end: end)
        func result(_ title: String) async throws -> QueryResult {
            let panel = try #require(panels.first { $0.title == title })
            return try await database.userTables.query(sql: panel.sql, parameters: parameters, deadline: .seconds(2))
        }
        let rate = try await result("Failure rate")
        #expect(rate.rows == [[5.0]])
        #expect(rate.usesTimeRange)
        let perDay = try await result("Runs per day by Flow")
        #expect(perDay.columns.map(\.name) == ["day", "flow", "runs"])
        #expect(Set(perDay.rows.compactMap { $0[0].stringValue }).count >= 30)
        let duration = try await result("Run duration by Flow")
        #expect(duration.columns.map(\.name) == ["bucket", "flow", "duration_ms"])
        let failures = try await result("Last failures")
        #expect(failures.rows.count == 20)
        #expect(failures.columns.map(\.name) == [
            "started_at",
            "flow_name",
            "failed_step",
            "error_code",
            "error_message",
        ])
        #expect(failures.rows.allSatisfy { $0[2] == "step_2" && $0[3] == "http_status" })
        let silent = try await result("Flows silent for a day")
        #expect(silent.rows.map { $0[0] } == ["Flow 10", "Flow 0"])
        #expect(!silent.usesTimeRange)
    }

    @Test("the windowed samples seek the runs indexes; no run view read scans action_executions")
    func plans() async throws {
        let end = Date()
        let database = try await Self.makeDatabase(end: end)
        let parameters = Self.parameters(days: 90, end: end)
        for (name, sql) in Self.statements {
            let plan = try await Self.plan(sql, parameters: parameters, in: database)
            if Self.printing {
                print("plan \(name):\n  " + plan.joined(separator: "\n  "))
            }
            let scans = plan.filter { $0.hasPrefix("SCAN") && !$0.contains("USING") }
            #expect(!scans.contains { $0.contains(" e") || $0.contains("action_executions") }, "\(name): \(plan)")
            if sql.contains(":from") {
                #expect(plan.contains { $0.contains("started_at") }, "\(name) uses no started_at index: \(plan)")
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
