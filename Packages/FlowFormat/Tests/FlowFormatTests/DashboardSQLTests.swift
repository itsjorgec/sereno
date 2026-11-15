// DashboardSQLTests — the tables panel SQL names, read from the text (D-127), and the validator's refusal.
import FlowEngine
@testable import FlowFormat
import Foundation
import Testing

@Suite("DashboardSQL")
struct DashboardSQLTests {
    @Test(arguments: [
        ("SELECT * FROM user_humidity", ["user_humidity"]),
        ("select * from User_Humidity h where h.value > 1", ["user_humidity"]),
        ("SELECT 1", []),
        ("SELECT a FROM user_a, user_b AS b, user_c c WHERE a = 1", ["user_a", "user_b", "user_c"]),
        (
            "SELECT * FROM user_a JOIN builtin_flows f ON 1 LEFT OUTER JOIN user_b USING (id)",
            ["user_a", "builtin_flows", "user_b"]
        ),
        ("SELECT * FROM user_a NATURAL JOIN user_b CROSS JOIN user_c", ["user_a", "user_b", "user_c"]),
        ("SELECT * FROM (SELECT * FROM runs) AS r", ["runs"]),
        ("SELECT * FROM user_a WHERE id IN (SELECT id FROM flows)", ["user_a", "flows"]),
        ("WITH recent AS (SELECT * FROM builtin_flow_runs) SELECT * FROM recent", ["builtin_flow_runs"]),
        ("WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 5) SELECT x FROM n", []),
        ("WITH a AS MATERIALIZED (SELECT 1), b AS NOT MATERIALIZED (SELECT 2) SELECT * FROM a, b", []),
        ("SELECT j.value FROM user_t, json_each(user_t.data) AS j", ["user_t", "json_each"]),
        ("SELECT * FROM main.user_t", ["user_t"]),
        ("SELECT * FROM other.user_t", ["other.user_t"]),
        ("SELECT * FROM \"user_t\" JOIN [runs] JOIN `flows`", ["user_t", "runs", "flows"]),
        ("SELECT 'FROM runs' AS s FROM user_t -- FROM flows\n/* JOIN actions */", ["user_t"]),
        ("SELECT a IS DISTINCT FROM b FROM user_t", ["user_t"]),
        ("SELECT * FROM user_t WHERE observed_at BETWEEN :from AND :to", ["user_t"]),
        ("SELECT * FROM pragma_table_info('runs')", ["pragma_table_info"]),
    ])
    func tablesRead(sql: String, expected: [String]) {
        #expect(DashboardSQL.tablesRead(sql) == expected, "\(sql)")
    }

    @Test func accessFollowsTheQueryGuard() {
        #expect(DashboardSQL.access("user_humidity") == .userTable)
        #expect(DashboardSQL.access("builtin_flow_runs") == .builtinView)
        #expect(DashboardSQL.access("device_state_log") == .viewSource)
        #expect(DashboardSQL.access("json_each") == .tableFunction)
        for name in ["runs", "flows", "action_executions", "sqlite_master", "pragma_table_info", "user_", "a.user_x"] {
            #expect(DashboardSQL.access(name) == .refused, "\(name)")
        }
    }

    @Test func theSamplesReadOnlyAllowedTables() {
        let samples = Dashboard.automationHealthPanels() + Dashboard.humidityPanels(source: .userTable)
            + Dashboard.humidityPanels(source: .deviceLog)
        for panel in samples {
            #expect(!DashboardSQL.tablesRead(panel.sql).isEmpty, "\(panel.title)")
            #expect(DashboardSQL.refusedTables(panel.sql).isEmpty, "\(panel.title)")
        }
    }

    @Test func aPanelNamingRunsIsAnError() throws {
        let json = DashboardValidatorTests.document(panels: [
            DashboardValidatorTests.panel(1, x: 0, y: 0, sql: "SELECT * FROM runs JOIN user_x"),
            DashboardValidatorTests.panel(2, x: 4, y: 0, sql: "SELECT * FROM builtin_flow_runs"),
        ])
        let result = DashboardValidatorTests.validate(json)
        let issue = try #require(result.errors.first)
        #expect(result.errors.count == 1)
        #expect(issue.code == .forbiddenTable)
        #expect(issue.panelTitle == "P1")
        #expect(issue.message == "Panel \"P1\" reads \"runs\"; panels read only user tables (user_*) and the "
            + "built-in views builtin_device_events, builtin_flow_runs and builtin_flows.")
        #expect(!result.isValid)
        #expect(result.document != nil)
    }
}
