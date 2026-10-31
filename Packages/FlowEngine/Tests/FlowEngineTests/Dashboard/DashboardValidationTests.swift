import FlowEngine
import Foundation
import Testing

@Suite("Dashboard validation (ADR 0031 §2, D-64)")
struct DashboardValidationTests {
    private func codes(_ dashboard: Dashboard) -> [DashboardIssue.Code] {
        dashboard.validationIssues().map(\.code)
    }

    private func dashboard(_ panels: [Panel], columns: Int = 12, name: String = "Home") -> Dashboard {
        Dashboard(slug: "home", name: name, grid: GridLayout.Config(columns: columns), panels: panels)
    }

    @Test("A valid dashboard has no issues")
    func valid() {
        #expect(codes(dashboard([gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4), gridPanel(3, 0, 4, 12, 2)]))
            .isEmpty)
    }

    @Test("Blank name and too few columns")
    func dashboardLevel() {
        #expect(codes(dashboard([], name: " \n")) == [.emptyName])
        #expect(codes(dashboard([], columns: 1)) == [.invalidColumns])
        let issue = dashboard([], columns: 0).validationIssues()[0]
        #expect(issue.panel == nil)
        #expect(issue.message.contains("0 columns"))
    }

    @Test("Duplicate panel ids are reported on the later panel")
    func duplicateID() {
        let issues = dashboard([gridPanel(1, 0, 0, 2, 2), gridPanel(1, 2, 0, 2, 2)]).validationIssues()
        #expect(issues.map(\.code) == [.duplicatePanelID])
        #expect(issues[0].panel == panelID(1))
    }

    @Test(
        "Frames out of bounds",
        arguments: [
            frame(-1, 0, 2, 2), frame(0, -1, 2, 2), frame(11, 0, 2, 2), frame(0, 0, 13, 2), frame(0, 0, 0, 2),
            frame(0, 0, 2, 0), frame(0, 0, -2, 2),
        ]
    )
    func outOfBounds(bad: GridFrame) {
        var panel = gridPanel(1, 0, 0, 2, 2)
        panel.frame = bad
        let issues = dashboard([panel]).validationIssues()
        #expect(issues.map(\.code) == [.frameOutOfBounds])
        #expect(issues[0].panel == panelID(1))
        #expect(issues[0].message.contains("12-column"))
    }

    @Test(
        "Frames under 2×2 are too small (D-64)",
        arguments: [frame(0, 0, 1, 2), frame(0, 0, 2, 1), frame(0, 0, 1, 1)]
    )
    func tooSmall(small: GridFrame) {
        var panel = gridPanel(1, 0, 0, 2, 2)
        panel.frame = small
        #expect(codes(dashboard([panel])) == [.frameTooSmall])
    }

    @Test("Overlaps are reported once per pair, on the later panel")
    func overlap() {
        let issues = dashboard([
            gridPanel(1, 0, 0, 4, 4), gridPanel(2, 2, 2, 4, 4), gridPanel(3, 4, 0, 4, 4), gridPanel(4, 8, 0, 4, 4),
        ]).validationIssues()
        #expect(issues.map(\.code) == [.overlap, .overlap])
        #expect(issues.map(\.panel) == [panelID(2), panelID(3)])
        #expect(issues.map(\.otherPanel) == [panelID(1), panelID(2)])
        #expect(issues[0].message == "Panel \"P2\" overlaps Panel \"P1\".")
    }

    @Test("Refresh: nil and 5 or more are fine; under 5 is not", arguments: [nil, 5, 60, 4, 0, -1] as [Int?])
    func refresh(seconds: Int?) {
        var panel = gridPanel(1, 0, 0, 2, 2)
        panel.refreshSeconds = seconds
        let expected: [DashboardIssue.Code] = (seconds ?? 5) < 5 ? [.refreshTooShort] : []
        #expect(codes(dashboard([panel])) == expected)
    }

    @Test(
        "SQL shape: leading SELECT or WITH after whitespace and comments",
        arguments: [
            ("SELECT 1", nil),
            ("  select * from user_t", nil),
            ("\n-- humidity\nWITH t AS (SELECT 1) SELECT * FROM t", nil),
            ("/* a */ /* b\n */Select 1", nil),
            ("", DashboardIssue.Code.emptySQL),
            ("   \n\t", .emptySQL),
            ("-- only a comment", .emptySQL),
            ("/* unterminated SELECT", .emptySQL),
            ("DELETE FROM user_t", .notReadQuery),
            ("(SELECT 1)", .notReadQuery),
            ("SELECTx 1", .notReadQuery),
            ("PRAGMA table_info(x)", .notReadQuery),
        ] as [(String, DashboardIssue.Code?)]
    )
    func sqlShape(sql: String, expected: DashboardIssue.Code?) {
        var panel = gridPanel(1, 0, 0, 2, 2)
        panel.sql = sql
        #expect(codes(dashboard([panel])) == (expected.map { [$0] } ?? []))
        #expect(Panel.isReadQueryShaped(sql) == (expected == nil))
    }

    @Test("Leading keyword extraction")
    func leadingKeyword() {
        #expect(Panel.leadingKeyword(of: "  WITH x") == "with")
        #expect(Panel.leadingKeyword(of: "-- c\n-- d\nselect") == "select")
        #expect(Panel.leadingKeyword(of: "/**/insert") == "insert")
        #expect(Panel.leadingKeyword(of: "(SELECT") == "(")
        #expect(Panel.leadingKeyword(of: "-") == "-")
        #expect(Panel.leadingKeyword(of: "/") == "/")
        #expect(Panel.leadingKeyword(of: "/*") == nil)
        #expect(Panel.leadingKeyword(of: "--") == nil)
    }

    @Test("An untitled panel is named Untitled panel in messages (D-65)")
    func untitled() {
        var panel = gridPanel(1, 0, 0, 2, 2)
        panel.title = "  "
        panel.sql = ""
        #expect(dashboard([panel]).validationIssues().map(\.message) == ["Untitled panel has no query."])
    }

    @Test("Issue order: dashboard, then each panel's id, frame, refresh and SQL, then overlaps")
    func order() {
        var first = gridPanel(1, 0, 0, 1, 2)
        first.refreshSeconds = 1
        first.sql = "UPDATE t"
        let second = gridPanel(1, 0, 0, 4, 4)
        #expect(codes(dashboard([first, second], name: "")) == [
            .emptyName, .frameTooSmall, .refreshTooShort, .notReadQuery, .duplicatePanelID, .overlap,
        ])
        #expect(Set(DashboardIssue.Code.allCases.map(\.rawValue)).count == DashboardIssue.Code.allCases.count)
    }
}
