// FlowRunsViewTests — migration v010's run views (`builtin_flow_runs`, `builtin_flows`; ADR 0031 §3 note
// 2026-11-15): the upgrade from v009, the values each column takes, and the query guard that admits the four tables
// behind them only through the views.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Run views: builtin_flow_runs and builtin_flows (v010)")
struct FlowRunsViewTests {
    /// Two Flows: `morning` (schedule trigger, one failed run with a retried step and one succeeded run) and
    /// `doorbell` (webhook and device-event triggers, one run still running). Timestamps are relative to `now`.
    static func insertHistory(_ db: Database, now: Date) throws {
        func at(_ seconds: TimeInterval) -> String {
            StoreTimestamp.string(from: now.addingTimeInterval(seconds))
        }
        try db.execute(sql: """
        INSERT INTO flows (id, slug, name, description, enabled, version, created_at, updated_at, tags) VALUES
        ('f-1', 'morning', 'Morning', 'secret plans', 1, 3, ?, ?, '["home"]'),
        ('f-2', 'doorbell', 'Doorbell', NULL, 0, 1, ?, ?, '[]')
        """, arguments: [at(-86400 * 10), at(-86400 * 2), at(-86400 * 5), at(-86400 * 5)])
        try db.execute(sql: """
        INSERT INTO actions (id, flow_id, slug, type, name, config) VALUES
        ('a-1', 'f-1', 'every_morning', 'schedule', 'Every morning', '{"cron":"0 7 * * *"}'),
        ('a-2', 'f-1', 'lights', 'device_action', 'Lights', '{"device":"lamp"}'),
        ('a-3', 'f-2', 'ring', 'webhook', 'Ring', '{"path":"/ring"}'),
        ('a-4', 'f-2', 'motion', 'device_event', 'Motion', '{}')
        """)
        try db.execute(sql: """
        INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at, error) VALUES
        ('r-1', 'f-1', 3, 'a-1', 'failed', ?, ?,
         '{"code":"timeout","message":"The action took longer than 10 s.","action":"lights"}'),
        ('r-2', 'f-1', 3, 'a-1', 'succeeded', ?, ?, NULL),
        ('r-3', 'f-2', 1, 'gone', 'running', ?, NULL, NULL)
        """, arguments: [at(-7200), at(-7200 + 1.5), at(-3600), at(-3600 + 0.25), at(-60)])
        try db.execute(sql: """
        INSERT INTO action_executions (id, run_id, action_id, action_slug, status, input, output, error,
            started_at, finished_at, attempt) VALUES
        ('e-1', 'r-1', 'a-1', 'every_morning', 'succeeded', '{"token":"hunter2"}', '{}', NULL, ?, ?, 1),
        ('e-2', 'r-1', 'a-2', 'lights', 'failed', '{}', NULL, '{"code":"timeout","message":"m"}', ?, ?, 3),
        ('e-3', 'r-2', 'a-1', 'every_morning', 'succeeded', '{}', '{}', NULL, ?, ?, 1),
        ('e-4', 'r-3', 'a-3', NULL, 'running', '{}', NULL, NULL, ?, NULL, 1)
        """, arguments: [at(-7200), at(-7199.9), at(-7199.9), at(-7198.5), at(-3600), at(-3599.75), at(-60)])
    }

    static func database(now: Date = Date()) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.write { db in try Self.insertHistory(db, now: now) }
        return database
    }

    static func rows(_ result: QueryResult) -> [[String: JSONValue]] {
        result.rows.map { Dictionary(uniqueKeysWithValues: zip(result.columns.map(\.name), $0)) }
    }

    // MARK: Migration

    @Test("v009 → v010 adds the two views over rows written before them")
    func upgradeFromV9() throws {
        let queue = try SchemaFixtureTests.database(upTo: "v009_capability_aliases")
        try queue.write { db in try Self.insertHistory(db, now: Date()) }
        try SchemaMigrator.migrator.migrate(queue)
        #expect(try queue.read(SchemaMigrator.appliedVersion) == 14)
        let (runs, flows) = try queue.read { db in
            try (
                Int.fetchOne(db, sql: "SELECT count(*) FROM builtin_flow_runs"),
                String.fetchAll(db, sql: "SELECT slug FROM builtin_flows ORDER BY slug")
            )
        }
        #expect(runs == 3)
        #expect(flows == ["doorbell", "morning"])
    }

    @Test("the guard's copy rebuilds the views from the same text the migration stored")
    func rebuiltViewsMatchStoredText() async throws {
        let database = try AppDatabase.inMemory()
        let stored = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT sql FROM sqlite_master
            WHERE name IN ('builtin_device_events', 'builtin_flow_runs', 'builtin_flows') ORDER BY name
            """)
        }
        #expect(stored == V013Homes.views(reading: .init()))
        #expect(V013Homes.viewNames == ["builtin_device_events", "builtin_flow_runs", "builtin_flows"])
    }

    // MARK: Values

    @Test("builtin_flow_runs: names, duration, error fields, steps, retries and the failed step")
    func flowRunsValues() async throws {
        let database = try await Self.database()
        let result = try await database.userTables.query(sql: "SELECT * FROM builtin_flow_runs ORDER BY started_at")
        #expect(result.columns.map(\.name) == [
            "id", "flow_id", "flow_slug", "flow_name", "flow_enabled", "trigger_slug", "trigger_name", "trigger_type",
            "status", "started_at", "finished_at", "duration_ms", "error_code", "error_message", "error_action",
            "steps", "retries", "failed_step", "home_id", "home",
        ])
        let rows = Self.rows(result)
        try #require(rows.count == 3)
        #expect(rows[0]["flow_name"] == "Morning")
        #expect(rows[0]["flow_enabled"] == 1)
        #expect(rows[0]["trigger_type"] == "schedule")
        #expect(rows[0]["trigger_slug"] == "every_morning")
        #expect(rows[0]["status"] == "failed")
        #expect(rows[0]["duration_ms"] == 1500)
        #expect(rows[0]["error_code"] == "timeout")
        #expect(rows[0]["error_message"] == "The action took longer than 10 s.")
        #expect(rows[0]["error_action"] == "lights")
        #expect(rows[0]["steps"] == 2)
        #expect(rows[0]["retries"] == 2)
        #expect(rows[0]["failed_step"] == "lights")
        #expect(rows[1]["duration_ms"] == 250)
        #expect(rows[1]["error_code"] == .null)
        #expect(rows[1]["retries"] == 0)
        #expect(rows[1]["failed_step"] == .null)
        // Running, and its trigger action no longer exists.
        #expect(rows[2]["duration_ms"] == .null)
        #expect(rows[2]["finished_at"] == .null)
        #expect(rows[2]["trigger_type"] == .null)
        #expect(rows[2]["flow_enabled"] == 0)
        #expect(rows[2]["steps"] == 1)
    }

    @Test("builtin_flows: trigger type (mixed when several), last run and the last-24-hours counts")
    func flowsValues() async throws {
        let database = try await Self.database()
        let result = try await database.userTables.query(sql: "SELECT * FROM builtin_flows ORDER BY slug")
        #expect(result.columns.map(\.name) == [
            "id", "slug", "name", "enabled", "version", "created_at", "updated_at", "trigger_type", "last_run_at",
            "last_run_status", "runs_24h", "failures_24h", "home_id", "home",
        ])
        let rows = Self.rows(result)
        try #require(rows.count == 2)
        let (doorbell, morning) = (rows[0], rows[1])
        #expect(doorbell["trigger_type"] == "mixed")
        #expect(doorbell["last_run_status"] == "running")
        #expect(doorbell["runs_24h"] == 1)
        #expect(doorbell["failures_24h"] == 0)
        #expect(morning["trigger_type"] == "schedule")
        #expect(morning["version"] == 3)
        #expect(morning["last_run_status"] == "succeeded")
        #expect(morning["runs_24h"] == 2)
        #expect(morning["failures_24h"] == 1)
    }

    @Test("a run older than a day leaves the 24-hour counts")
    func oldRunsLeaveTheDay() async throws {
        let database = try await Self.database(now: Date().addingTimeInterval(-3 * 86400))
        let counts = try await database.userTables.query(
            sql: "SELECT sum(runs_24h), sum(failures_24h), count(last_run_at) FROM builtin_flows"
        )
        #expect(counts.rows == [[0, 0, 2]])
    }

    // MARK: Guard

    @Test("reading the views is admitted; tablesRead names the view and the tables behind it", arguments: [
        "SELECT * FROM builtin_flow_runs",
        "SELECT count(*) FROM builtin_flow_runs",
        "SELECT count(*) FROM builtin_flows",
        "SELECT name, runs_24h FROM builtin_flows",
        "WITH runs AS (SELECT * FROM builtin_flow_runs) SELECT count(*) FROM runs",
        "SELECT f.name, r.status FROM builtin_flows f JOIN builtin_flow_runs r ON r.flow_id = f.id",
        "SELECT flow_name FROM builtin_flow_runs WHERE flow_id IN (SELECT id FROM builtin_flows WHERE enabled)",
    ])
    func viewsAdmitted(sql: String) async throws {
        let database = try await Self.database()
        let result = try await database.userTables.query(sql: sql)
        // `count(*)` reads no column of the view, so the region names only the tables behind it.
        #expect(result.tablesRead.contains("runs") || result.tablesRead.contains("flows"), "\(result.tablesRead)")
        #expect(result.tablesRead.isSubset(of: Set(UserTables.builtinViews + UserTables.viewOnlyTables)))
    }

    @Test("naming a table behind the run views is refused, however it is written", arguments: [
        ("SELECT * FROM runs", "runs"),
        ("SELECT count(*) FROM runs", "runs"),
        ("SELECT count(*) FROM builtin_flows, flows", "flows"),
        ("SELECT input, output FROM action_executions", "action_executions"),
        ("SELECT config FROM actions", "actions"),
        ("SELECT description, tags FROM flows", "flows"),
        ("SELECT * FROM main.runs", "runs"),
        ("SELECT * FROM \"action_executions\"", "action_executions"),
        ("SELECT * FROM [Runs]", "runs"),
        (
            "SELECT r.*, e.input FROM builtin_flow_runs r JOIN action_executions e ON e.run_id = r.id",
            "action_executions"
        ),
        ("SELECT * FROM builtin_flow_runs WHERE id IN (SELECT run_id FROM action_executions)", "action_executions"),
        ("SELECT flow_name FROM builtin_flow_runs UNION SELECT input FROM action_executions", "action_executions"),
        (
            "WITH builtin_flow_runs AS (SELECT input FROM action_executions) SELECT * FROM builtin_flow_runs",
            "action_executions"
        ),
        ("SELECT (SELECT error FROM action_executions LIMIT 1) FROM builtin_flows", "action_executions"),
    ])
    func directReadsRefused(sql: String, table: String) async throws {
        let database = try await Self.database()
        let error = await #expect(throws: QueryError.self) { try await database.userTables.query(sql: sql) }
        #expect(error?.kind == .forbiddenTable(table), "\(sql): \(String(describing: error))")
        #expect(error?.message.contains("builtin_flow_runs") == true)
    }

    @Test("the region check alone refuses columns the views never read (the plan path)")
    func footprintRefuses() async throws {
        let database = try await Self.database()
        try await database.read { db in
            for sql in [
                "SELECT input FROM action_executions", "SELECT config FROM actions", "SELECT tags FROM flows",
                "SELECT flow_version FROM runs",
            ] {
                let region = try db.makeStatement(sql: sql).databaseRegion
                #expect(throws: QueryError.self, "\(sql)") { try UserTables.checkTables(read: region, db: db) }
            }
            for sql in [
                "SELECT * FROM builtin_flow_runs", "SELECT * FROM builtin_flows", "SELECT count(*) FROM builtin_flows",
            ] {
                let region = try db.makeStatement(sql: sql).databaseRegion
                _ = try UserTables.checkTables(read: region, db: db)
            }
        }
    }

    @Test("the panel path, the 1,000-row cap and other tables behave as before")
    func unchangedPaths() async throws {
        let database = try await Self.database()
        let parameters = PanelQueryParameters(from: Date().addingTimeInterval(-86400), to: Date(), bucketSeconds: 60)
        let windowed = try await database.userTables.query(
            sql: "SELECT count(*) FROM builtin_flow_runs WHERE started_at BETWEEN :from AND :to",
            parameters: parameters, deadline: .seconds(2)
        )
        #expect(windowed.rows == [[3]])
        #expect(windowed.usesTimeRange)
        let capped = try await database.userTables.query(sql: "SELECT * FROM builtin_flow_runs", limit: 2)
        #expect(capped.rows.count == 2)
        #expect(capped.isTruncated)
        // The device log's tables stay readable by name (unchanged), the other engine tables stay refused.
        _ = try await database.userTables.query(sql: "SELECT count(*) FROM device_state_log")
        let settings = await #expect(throws: QueryError.self) {
            try await database.userTables.query(sql: "SELECT * FROM settings")
        }
        #expect(settings?.kind == .forbiddenTable("settings"))
        await #expect(throws: QueryError.self) {
            try await database.userTables.query(sql: "DELETE FROM builtin_flow_runs")
        }
    }

    @Test("a user table query that also reads a run view compiles in the copy with Sereno's own functions")
    func userTablesAndFunctionsInTheCopy() async throws {
        let database = try await Self.database()
        try await database.userTables.createTable("notes", columns: [DeclaredColumn(name: "flow", type: .text)])
        let result = try await database.userTables.query(sql: """
        SELECT sereno_lower(r.flow_name), n.flow FROM builtin_flow_runs r
        LEFT JOIN user_notes n ON n.flow = r.flow_slug COLLATE NOCASE
        """)
        #expect(result.rows.count == 3)
        #expect(result.tablesRead.contains("user_notes"))
    }
}
