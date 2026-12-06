import FlowEngine
@testable import FlowStore
import Foundation
import Testing

/// The panel query contract (ADR 0031 §3): `tablesRead`, the per-query deadline, and the allowlist on `dashboards`.
@Suite("Dashboard query contract")
struct DashboardQueryTests {
    private func makeDatabase() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("humidity", columns: [DeclaredColumn(name: "device_id", type: .text)])
        try await database.userTables.insert(["device_id": "lamp", "value": 40], into: "humidity")
        return database
    }

    @Test("tablesRead lists a user table, builtin_device_events and the tables behind it")
    func tablesReadJoin() async throws {
        let tables = try await makeDatabase().userTables
        let result = try await tables.query(sql: """
        SELECT h.device_id, e.capability FROM user_humidity h
        LEFT JOIN builtin_device_events e ON e.device_id = h.device_id
        """)
        #expect(result.tablesRead == ["user_humidity", "builtin_device_events", "device_state_log", "devices_cache"])
        #expect(result.rows.count == 1)
        let single = try await tables.query(sql: "SELECT COUNT(*) FROM user_humidity")
        #expect(single.tablesRead == ["user_humidity"])
        let none = try await tables.query(sql: "SELECT 1")
        #expect(none.tablesRead.isEmpty)
    }

    @Test("the allowlist refuses the dashboards table")
    func dashboardsRefused() async throws {
        let tables = try await makeDatabase().userTables
        await #expect(throws: QueryError(
            kind: .forbiddenTable("dashboards"),
            message: "Queries can read only user tables (user_*) and the built-in views; “dashboards” is not one."
        )) {
            try await tables.query(sql: "SELECT definition FROM dashboards")
        }
        await #expect(throws: QueryError.self) {
            try await tables.query(
                sql: "SELECT h.id FROM user_humidity h JOIN dashboards d ON 1",
                deadline: .seconds(2)
            )
        }
    }

    @Test("a slow query past a 50 ms deadline fails with timedOut and the connection stays usable")
    func deadlineInterrupts() async throws {
        let tables = try await makeDatabase().userTables
        let slow = """
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000000000)
        SELECT COUNT(*) FROM n
        """
        let started = ContinuousClock.now
        do {
            _ = try await tables.query(sql: slow, deadline: .milliseconds(50))
            Issue.record("expected the deadline to interrupt the query")
        } catch let error as QueryError {
            #expect(error.kind == .timedOut(.milliseconds(50)))
            #expect(error.message == "The query took longer than 0.05 s.")
        }
        #expect(ContinuousClock.now - started < PerfBudget.scaled(.seconds(2)))
        let after = try await tables.query(sql: "SELECT COUNT(*) FROM user_humidity")
        #expect(after.rows == [[1]])
        // The handler is cleared: the unbounded path runs a query longer than the old deadline to completion.
        let unbounded = try await tables.query(sql: """
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 300000) SELECT COUNT(*) FROM n
        """)
        #expect(unbounded.rows == [[300_000]])
    }

    @Test("a fast query under a deadline succeeds with its rows")
    func deadlineFastQuery() async throws {
        let tables = try await makeDatabase().userTables
        let result = try await tables.query(
            sql: "SELECT json_extract(data, '$.value') FROM user_humidity WHERE device_id = ?",
            arguments: [.text("lamp")], deadline: .seconds(2)
        )
        #expect(result.rows == [[40]])
        #expect(result.tablesRead == ["user_humidity"])
        let unlimited = try await tables.query(sql: "SELECT 1", deadline: nil)
        #expect(unlimited.rows == [[1]])
    }

    @Test("deadline formatting and conversion")
    func deadlineHelpers() {
        #expect(QueryDeadline.seconds(.seconds(2)) == "2")
        #expect(QueryDeadline.seconds(.milliseconds(50)) == "0.05")
        #expect(QueryDeadline.nanoseconds(.milliseconds(50)) == 50_000_000)
        #expect(QueryDeadline.nanoseconds(.seconds(-1)) == 0)
    }
}
