// TimeRangePlacementTests — where "Use dashboard time range" puts the clause (D-119 note 2026-11-13): the end of a
// top-level WHERE, else a new WHERE after the top-level FROM's clause, on its own line in a multi-line statement,
// with strings, quoted identifiers, comments and subqueries skipped; the caret fallback for statements it cannot
// place; and the editor model producing exactly the pure function's output.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard time range placement")
struct TimeRangePlacementTests {
    static let clause = "created_at BETWEEN :from AND :to"

    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        let sql: String
        let expected: String
        let placement: TimeRangePlacement
        var caret: Int?
        var column = "created_at"

        var testDescription: String {
            name
        }
    }

    static let placed: [Case] = [
        Case(
            name: "single line with WHERE", sql: "SELECT * FROM t WHERE a = 1",
            expected: "SELECT * FROM t WHERE a = 1 AND \(clause)", placement: .extendedWhere
        ),
        Case(
            name: "single line, WHERE then ORDER BY and LIMIT",
            sql: "SELECT * FROM t WHERE a = 1 ORDER BY b LIMIT 5",
            expected: "SELECT * FROM t WHERE a = 1 AND \(clause) ORDER BY b LIMIT 5", placement: .extendedWhere
        ),
        Case(
            name: "multi-line, WHERE then GROUP BY, ORDER BY, LIMIT",
            sql: "SELECT room, avg(v)\nFROM t\nWHERE a = 1\nGROUP BY room\nORDER BY room\nLIMIT 10",
            expected: "SELECT room, avg(v)\nFROM t\nWHERE a = 1\nAND \(clause)\nGROUP BY room\nORDER BY room\nLIMIT 10",
            placement: .extendedWhere
        ),
        Case(
            name: "multi-line keeps the WHERE line's indent",
            sql: "SELECT room\n  FROM t\n  WHERE a = 1\n    AND b = 2\n  ORDER BY room",
            expected: "SELECT room\n  FROM t\n  WHERE a = 1\n    AND b = 2\n  AND \(clause)\n  ORDER BY room",
            placement: .extendedWhere
        ),
        Case(
            name: "HAVING and WINDOW end the WHERE too",
            sql: "SELECT a, count(*) FROM t WHERE b > 0 GROUP BY a HAVING count(*) > 1",
            expected: "SELECT a, count(*) FROM t WHERE b > 0 AND \(clause) GROUP BY a HAVING count(*) > 1",
            placement: .extendedWhere
        ),
        Case(
            name: "no WHERE, single line", sql: "SELECT * FROM t ORDER BY 1",
            expected: "SELECT * FROM t WHERE \(clause) ORDER BY 1", placement: .addedWhere
        ),
        Case(
            name: "no WHERE, multi-line", sql: "SELECT a\nFROM t\nGROUP BY a",
            expected: "SELECT a\nFROM t\nWHERE \(clause)\nGROUP BY a", placement: .addedWhere
        ),
        Case(
            name: "a WHERE only inside a subquery attaches to the outer FROM",
            sql: "SELECT * FROM (SELECT * FROM t WHERE a = 1) AS s ORDER BY 1",
            expected: "SELECT * FROM (SELECT * FROM t WHERE a = 1) AS s WHERE \(clause) ORDER BY 1",
            placement: .addedWhere
        ),
        Case(
            name: "ORDER BY inside OVER (…) is not the end of FROM",
            sql: "SELECT row_number() OVER (ORDER BY a) AS n FROM t LIMIT 5",
            expected: "SELECT row_number() OVER (ORDER BY a) AS n FROM t WHERE \(clause) LIMIT 5",
            placement: .addedWhere
        ),
        Case(
            name: "a string literal containing where", sql: "SELECT 'where it''s' AS w FROM t",
            expected: "SELECT 'where it''s' AS w FROM t WHERE \(clause)", placement: .addedWhere
        ),
        Case(
            name: "a -- where comment", sql: "SELECT a -- where\nFROM t",
            expected: "SELECT a -- where\nFROM t\nWHERE \(clause)", placement: .addedWhere
        ),
        Case(
            name: "a trailing comment stays after the clause", sql: "SELECT * FROM t WHERE a = 1 -- recent",
            expected: "SELECT * FROM t WHERE a = 1 AND \(clause) -- recent", placement: .extendedWhere
        ),
        Case(
            name: "a /* where */ comment", sql: "SELECT /* where */ a FROM t",
            expected: "SELECT /* where */ a FROM t WHERE \(clause)", placement: .addedWhere
        ),
        Case(
            name: "quoted identifiers", sql: "SELECT \"where\" FROM \"my table\" WHERE [order] = 1 ORDER BY `group`",
            expected: "SELECT \"where\" FROM \"my table\" WHERE [order] = 1 AND \(clause) ORDER BY `group`",
            placement: .extendedWhere
        ),
        Case(
            name: "a column that is not a plain identifier is quoted", sql: "SELECT * FROM t",
            expected: "SELECT * FROM t WHERE \"my col\" BETWEEN :from AND :to", placement: .addedWhere,
            column: "my col"
        ),
        Case(
            name: "trailing ;", sql: "SELECT * FROM t WHERE a = 1;",
            expected: "SELECT * FROM t WHERE a = 1 AND \(clause);", placement: .extendedWhere
        ),
        Case(
            name: "trailing ; and newline", sql: "SELECT * FROM t;\n",
            expected: "SELECT * FROM t WHERE \(clause);\n", placement: .addedWhere
        ),
        Case(
            name: "trailing newline", sql: "SELECT *\nFROM t\n",
            expected: "SELECT *\nFROM t\nWHERE \(clause)\n", placement: .addedWhere
        ),
        Case(
            name: "CRLF line endings", sql: "SELECT *\r\nFROM t\r\nWHERE a = 1\r\nORDER BY 1\r\n",
            expected: "SELECT *\r\nFROM t\r\nWHERE a = 1\r\nAND \(clause)\r\nORDER BY 1\r\n", placement: .extendedWhere
        ),
        Case(
            name: "a top-level OR is wrapped so the range applies to every row",
            sql: "SELECT * FROM t WHERE a = 1 OR b = 2 LIMIT 3",
            expected: "SELECT * FROM t WHERE (a = 1 OR b = 2) AND \(clause) LIMIT 3", placement: .extendedWhere
        ),
        Case(
            name: "an OR inside parentheses is left alone", sql: "SELECT * FROM t WHERE (a = 1 OR b = 2)",
            expected: "SELECT * FROM t WHERE (a = 1 OR b = 2) AND \(clause)", placement: .extendedWhere
        ),
        Case(
            name: "an empty WHERE takes the clause without AND", sql: "SELECT * FROM t WHERE",
            expected: "SELECT * FROM t WHERE \(clause)", placement: .extendedWhere
        ),
        Case(
            name: ":to already used", sql: "SELECT * FROM t WHERE x < :to",
            expected: "SELECT * FROM t WHERE x < :to AND \(clause)", placement: .extendedWhere
        ),
        Case(
            name: "the caret is ignored when the statement can be read", sql: "SELECT * FROM t WHERE a = 1",
            expected: "SELECT * FROM t WHERE a = 1 AND \(clause)", placement: .extendedWhere, caret: 0
        ),
    ]

    static let fallbacks: [Case] = [
        Case(
            name: "no FROM, caret at the end", sql: "SELECT 1", expected: "SELECT 1 \(clause)",
            placement: .atCaret, caret: 8
        ),
        Case(
            name: "no FROM, no caret", sql: "SELECT 1", expected: "SELECT 1 \(clause)", placement: .atCaret
        ),
        Case(
            name: "no FROM, caret at the start", sql: "SELECT 1", expected: "\(clause) SELECT 1",
            placement: .atCaret, caret: 0
        ),
        Case(
            name: "no FROM, caret in the middle", sql: "SELECT 1", expected: "SELECT \(clause) 1",
            placement: .atCaret, caret: 6
        ),
        Case(
            name: "UNION", sql: "SELECT a FROM t UNION SELECT a FROM u",
            expected: "SELECT a FROM t \(clause) UNION SELECT a FROM u", placement: .atCaret, caret: 15
        ),
        Case(
            name: "WITH", sql: "WITH x AS (SELECT 1 AS a) SELECT a FROM x",
            expected: "WITH x AS (SELECT 1 AS a) SELECT a FROM x \(clause)", placement: .atCaret
        ),
        Case(
            name: "an unclosed string", sql: "SELECT * FROM t WHERE a = 'x",
            expected: "SELECT * FROM t WHERE a = 'x \(clause)", placement: .atCaret
        ),
        Case(
            name: "two statements", sql: "SELECT 1 FROM t; SELECT 2 FROM u",
            expected: "SELECT 1 FROM t; SELECT 2 FROM u \(clause)", placement: .atCaret
        ),
        Case(
            name: "FROM with nothing after it", sql: "SELECT * FROM",
            expected: "SELECT * FROM \(clause)", placement: .atCaret
        ),
    ]

    @Test("the clause is placed by reading the statement", arguments: placed + fallbacks)
    func place(_ example: Case) {
        let edit = TimeRangeInsert.place(column: example.column, into: example.sql, caret: example.caret)
        #expect(edit.sql == example.expected)
        #expect(edit.placement == example.placement)
        let before = (edit.sql as NSString).substring(to: edit.caret)
        #expect(before.hasSuffix("BETWEEN :from AND :to"), "the caret lands after the clause")
    }

    @Test("the editor model's SQL after a press equals the pure function's output", arguments: placed + fallbacks)
    @MainActor
    func editor(_ example: Case) {
        let panel = Panel(
            title: "T", frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: .stat(StatOptions()),
            sql: example.sql
        )
        let editor = PanelEditorModel(panel: panel, columns: 12) { _ in DashboardModel.emptyResult }
        editor.timeRangeColumn = example.column
        editor.sqlCaret = example.caret
        editor.insertTimeRange()
        let edit = TimeRangeInsert.place(column: example.column, into: example.sql, caret: example.caret)
        #expect(editor.sql == edit.sql)
        #expect(editor.sqlCaret == edit.caret)
        #expect(editor.timeRangePlacement == example.placement)
        #expect(!editor.canInsertTimeRange)
    }

    @Test("each placement has its own note")
    func notes() {
        let notes = [TimeRangePlacement.extendedWhere, .addedWhere, .atCaret].map(\.note)
        #expect(Set(notes).count == 3)
    }
}
