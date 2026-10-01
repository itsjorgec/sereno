// SQLAutocompleteTests — the query-mode autocomplete contexts and keys (DESIGN §10 "Query mode", §8 keys).

@testable import FlowUI
import Testing

@Suite("SQL autocomplete")
@MainActor
struct SQLAutocompleteTests {
    private let schema = DataPreview.schema

    private func context(_ text: String) -> SQLCompletionContext {
        SQLAutocomplete.context(text: text, caret: text.utf16.count, schema: schema)
    }

    private func labels(_ text: String) -> [String] {
        SQLAutocomplete.completions(for: context(text), schema: schema).map(\.label)
    }

    @Test("after FROM and after a comma in FROM it offers tables, with row counts")
    func tablesAfterFrom() {
        #expect(context("SELECT * FROM ").kind == .table)
        #expect(context("SELECT * FROM user_readings, ").kind == .table)
        #expect(context("select * from re").term == "re")
        #expect(labels("SELECT * FROM ") == ["user_readings", "user_door_events"])
        #expect(labels("SELECT * FROM door").first == "user_door_events")
        let first = SQLAutocomplete.completions(for: context("SELECT * FROM "), schema: schema).first
        #expect(first?.detail == "48 rows")
        #expect(first?.badge == "table")
    }

    @Test("after SELECT it offers * and the columns of the tables in FROM, with type badges")
    func columnsAfterSelect() {
        let text = "SELECT  FROM user_readings"
        let ctx = SQLAutocomplete.context(text: text, caret: 7, schema: schema)
        #expect(ctx.kind == .column(tables: ["readings"], qualified: false, star: true))
        let items = SQLAutocomplete.completions(for: ctx, schema: schema)
        #expect(items.first?.label == "*")
        #expect(items.contains { $0.label == "temperature_c" && $0.badge == "num" })
        #expect(items.contains { $0.label == "motion" && $0.badge == "bool" })
        #expect(!items.contains { $0.label == "door" }, "only tables named in FROM")
    }

    @Test("after WHERE, AND, ORDER BY and a comma in SELECT it offers columns")
    func columnsInClauses() {
        let tail = " FROM user_readings"
        for head in [
            "SELECT room, ",
            "SELECT * FROM user_readings WHERE ",
            "SELECT * FROM user_readings WHERE a = 1 AND ",
            "SELECT * FROM user_readings ORDER BY ",
        ] {
            let ctx = SQLAutocomplete.context(text: head + tail, caret: head.utf16.count, schema: schema)
            guard case .column = ctx.kind else {
                Issue.record("\(head): \(ctx.kind)")
                continue
            }
        }
    }

    @Test("two tables in FROM qualify column names; table. narrows to that table")
    func qualifiedColumns() {
        let text = "SELECT  FROM user_readings, user_door_events"
        let both = SQLAutocomplete.completions(
            for: SQLAutocomplete.context(text: text, caret: 7, schema: schema), schema: schema
        )
        #expect(both.contains { $0.label == "user_readings.room" })
        #expect(both.contains { $0.label == "user_door_events.door" })
        let dotted = "SELECT user_door_events. FROM user_door_events"
        let ctx = SQLAutocomplete.context(text: dotted, caret: 24, schema: schema)
        #expect(ctx.kind == .column(tables: ["door_events"], qualified: true, star: false))
        #expect(SQLAutocomplete.completions(for: ctx, schema: schema).map(\.label).contains("door"))
    }

    @Test("after a column in WHERE it offers operators")
    func operatorsAfterColumn() {
        #expect(context("SELECT * FROM user_readings WHERE room ").kind == .comparison)
        #expect(labels("SELECT * FROM user_readings WHERE room ").starts(with: ["=", "!="]))
        #expect(context("SELECT * FROM user_readings WHERE nope ").kind == .keyword)
    }

    @Test("elsewhere it offers keywords and functions; functions put the caret inside the parentheses")
    func keywordsAndFunctions() {
        #expect(context("SEL").kind == .keyword)
        #expect(labels("SEL").first == "SELECT")
        let count = SQLAutocomplete.completions(for: context("SELECT * FROM user_readings LIMIT 5 cou"), schema: schema)
            .first { $0.badge == "fn" }
        #expect(count?.insert == "COUNT()")
        #expect(count?.caretOffset == -1)
    }

    @Test("nothing inside a string literal or a comment")
    func noneInStrings() {
        #expect(context("SELECT * FROM user_readings WHERE room = 'at").kind == .none)
        #expect(context("SELECT 1 -- FROM ").kind == .none)
        #expect(context("SELECT 'it''s' FROM ").kind == .table, "doubled quotes stay inside the string")
    }

    @Test("sourceTables reads FROM and JOIN lists, aliases included")
    func sourceTables() {
        let text = "SELECT * FROM user_readings r JOIN user_door_events d ON 1"
        #expect(SQLAutocomplete.sourceTables(in: text, schema: schema).map(\.name) == ["readings", "door_events"])
        #expect(SQLAutocomplete.sourceTables(in: "SELECT 1", schema: schema).isEmpty)
    }

    @Test("the model opens on a typed term or after FROM, moves with wrap-around, and accepts as an edit")
    func modelKeys() throws {
        let model = SQLAutocompleteModel(schema: schema, openTable: "door_events")
        model.update(text: "SELECT * FROM ", caret: 14)
        #expect(model.isOpen)
        #expect(model.header == "Tables")
        #expect(model.items.first?.label == "user_door_events", "the open table comes first")
        model.moveSelection(by: -1)
        #expect(model.selectedIndex == model.completions.count - 1)
        model.moveSelection(by: 1)
        let edit = try #require(model.accept())
        #expect(edit.applied(to: "SELECT * FROM ") == "SELECT * FROM user_door_events")
        #expect(edit.caret == 30)
        #expect(!model.isOpen)
    }

    @Test("the model replaces the typed term and closes on a keyword position without a term")
    func modelReplacesTerm() throws {
        let model = SQLAutocompleteModel(schema: schema)
        model.update(text: "SELECT * FROM user_readings WHERE temp", caret: 38)
        #expect(model.isOpen)
        let edit = try #require(model.accept())
        #expect(edit
            .applied(to: "SELECT * FROM user_readings WHERE temp") == "SELECT * FROM user_readings WHERE temperature_c")
        model.update(text: "SELECT 1 ", caret: 9)
        #expect(!model.isOpen)
        model.update(text: "SELECT 1 ", caret: 9, explicit: true)
        #expect(model.isOpen, "⌃Space opens anywhere")
        #expect(model.header == "Keywords & functions")
    }

    @Test("a function accepted through the model lands the caret between its parentheses")
    func modelFunctionCaret() throws {
        let model = SQLAutocompleteModel(schema: schema)
        let text = "SELECT * FROM user_readings LIMIT 1 json_ex"
        model.update(text: text, caret: text.utf16.count)
        let index = try #require(model.completions.firstIndex { $0.label == "json_extract()" })
        let edit = try #require(model.accept(at: index))
        let result = edit.applied(to: text)
        #expect(result.hasSuffix("json_extract()"))
        #expect(edit.caret == result.utf16.count - 1)
    }
}
