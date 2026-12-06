// TableFilterMatcherTests — the in-memory filter rules of D-103, operator by operator, with the SQL semantics
// FlowStore's `UserTables.condition` has: NULL handling, case, inclusive ends, "last 24 h" and unreadable values.

import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Table filter matcher")
struct TableFilterMatcherTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func match(
        _ op: RowFilter.Operator, _ value: String = "", _ second: String = "", type: ColumnType,
        _ cell: TableFilterValue
    ) -> Bool {
        TableFilterMatcher.matches(
            RowFilter(column: "c", op: op, value: value, secondValue: second), type: type, value: cell, now: now
        )
    }

    // MARK: Text

    @Test("text is / is not: exact and case-sensitive, as SQL `=`; is not keeps NULL")
    func textEquals() {
        #expect(match(.equals, "Kitchen", type: .text, .text("Kitchen")))
        #expect(!match(.equals, "kitchen", type: .text, .text("Kitchen")))
        #expect(!match(.equals, "Kitchen", type: .text, .text("Kitchen ")))
        #expect(!match(.equals, "Kitchen", type: .text, .none))
        #expect(match(.equals, "", type: .text, .text("")))
        #expect(match(.notEquals, "kitchen", type: .text, .text("Kitchen")))
        #expect(!match(.notEquals, "Kitchen", type: .text, .text("Kitchen")))
        #expect(match(.notEquals, "Kitchen", type: .text, .none), "NULL passes `IS NULL OR <>`")
    }

    @Test("text is compares Unicode scalars (BINARY), not canonical equivalence")
    func textBinary() {
        let composed = "Caf\u{E9}"
        let decomposed = "Cafe\u{301}"
        #expect(composed == decomposed, "Swift calls them equal")
        #expect(!match(.equals, composed, type: .text, .text(decomposed)))
        #expect(match(.notEquals, composed, type: .text, .text(decomposed)))
    }

    @Test("contains / starts with: LIKE, case-insensitive for ASCII only, wildcards literal")
    func textLike() {
        #expect(match(.contains, "ITCH", type: .text, .text("Kitchen")))
        #expect(match(.startsWith, "kit", type: .text, .text("Kitchen")))
        #expect(!match(.startsWith, "chen", type: .text, .text("Kitchen")))
        #expect(!match(.contains, "ä", type: .text, .text("Ärger")), "LIKE folds ASCII only")
        #expect(match(.contains, "Ä", type: .text, .text("Ärger")))
        #expect(!match(.contains, "%", type: .text, .text("Kitchen")))
        #expect(match(.contains, "%", type: .text, .text("50%")))
        #expect(!match(.contains, "_", type: .text, .text("ab")))
        #expect(match(.contains, "", type: .text, .text("")), "an empty value matches every non-NULL cell")
        #expect(!match(.contains, "", type: .text, .none))
        #expect(!match(.startsWith, "longer", type: .text, .text("long")))
    }

    @Test("is empty is NULL or \"\"; is not empty is neither")
    func textEmpty() {
        #expect(match(.isEmpty, type: .text, .none))
        #expect(match(.isEmpty, type: .text, .text("")))
        #expect(!match(.isEmpty, type: .text, .text(" ")))
        #expect(match(.isNotEmpty, type: .text, .text(" ")))
        #expect(!match(.isNotEmpty, type: .text, .none))
        #expect(!match(.isNotEmpty, type: .text, .text("")))
    }

    @Test("a list cell: positive operators need one match, negative ones none")
    func textList() {
        let cell = TableFilterValue.texts(["On / off", "Humidity"])
        #expect(match(.contains, "humid", type: .text, cell))
        #expect(match(.equals, "Humidity", type: .text, cell))
        #expect(match(.startsWith, "On", type: .text, cell))
        #expect(!match(.notEquals, "Humidity", type: .text, cell))
        #expect(match(.notEquals, "Battery", type: .text, cell))
        #expect(match(.isNotEmpty, type: .text, cell))
        #expect(!match(.isEmpty, type: .text, cell))
        #expect(match(.isEmpty, type: .text, .texts([])), "an empty list is NULL")
        #expect(match(.notEquals, "x", type: .text, .texts([])))
    }

    // MARK: Number

    @Test("numbers: every comparison; NULL never matches, not even ≠")
    func numbers() {
        let cell = TableFilterValue.number(10)
        #expect(match(.eq, "10", type: .number, cell))
        #expect(match(.eq, " 10.0 ", type: .number, cell), "trimmed, numeric")
        #expect(match(.ne, "9", type: .number, cell))
        #expect(!match(.ne, "10", type: .number, cell))
        #expect(match(.gt, "9.5", type: .number, cell))
        #expect(!match(.gt, "10", type: .number, cell))
        #expect(match(.ge, "10", type: .number, cell))
        #expect(match(.lt, "11", type: .number, cell))
        #expect(!match(.lt, "10", type: .number, cell))
        #expect(match(.le, "10", type: .number, cell))
        #expect(match(.eq, "1e1", type: .number, cell))
        // The list operators read `values`, not `value`; "is none of" keeps NULL (D-106, the parity tests).
        for op in RowFilter.Operator.operators(for: .number) where !op.takesValueList {
            #expect(!match(op, "10", "20", type: .number, .none), "NULL \(op.label)")
        }
    }

    @Test("between is inclusive and takes its ends in either order")
    func numberBetween() {
        #expect(match(.between, "10", "20", type: .number, .number(10)))
        #expect(match(.between, "10", "20", type: .number, .number(20)))
        #expect(match(.between, "20", "10", type: .number, .number(15)))
        #expect(!match(.between, "10", "20", type: .number, .number(20.5)))
    }

    @Test("an unreadable number matches nothing")
    func numberInvalid() {
        #expect(!match(.eq, "abc", type: .number, .number(0)))
        #expect(!match(.ne, "abc", type: .number, .number(0)))
        #expect(!match(.eq, "", type: .number, .number(0)))
        #expect(!match(.eq, "inf", type: .number, .number(.infinity)))
        #expect(!match(.eq, "nan", type: .number, .number(0)))
        #expect(!match(.between, "1", "", type: .number, .number(1)))
    }

    // MARK: Boolean

    @Test("booleans: is true / is false; NULL is neither")
    func booleans() {
        #expect(match(.isTrue, type: .boolean, .boolean(true)))
        #expect(!match(.isTrue, type: .boolean, .boolean(false)))
        #expect(match(.isFalse, type: .boolean, .boolean(false)))
        #expect(!match(.isFalse, type: .boolean, .none))
        #expect(!match(.isTrue, type: .boolean, .none))
    }

    // MARK: Date

    private func match(
        _ op: RowFilter.Operator, _ value: String = "", _ second: String = "", in zone: TimeZone,
        _ cell: TableFilterValue
    ) -> Bool {
        TableFilterMatcher.matches(
            RowFilter(column: "c", op: op, value: value, secondValue: second), type: .datetime, value: cell, now: now,
            timeZone: zone
        )
    }

    private static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt

    @Test("before / after a timestamp are strict instants, with or without an offset")
    func dates() throws {
        let midnight = try #require(StoreTimestamp.date(from: "2026-09-30T00:00:00.000Z"))
        let stamp = "2026-09-30T00:00:00Z"
        #expect(match(.before, stamp, in: Self.chicago, .date(midnight.addingTimeInterval(-0.001))))
        #expect(!match(.before, stamp, in: Self.chicago, .date(midnight)))
        #expect(!match(.after, stamp, in: Self.chicago, .date(midnight)))
        #expect(match(.after, stamp, in: Self.chicago, .date(midnight.addingTimeInterval(1))))
        #expect(match(.after, "2026-09-30T10:00:00Z", in: Self.chicago, .date(midnight.addingTimeInterval(36001))))
        #expect(match(.after, "2026-09-30T12:00:00+02:00", in: Self.chicago, .date(midnight.addingTimeInterval(36001))))
        #expect(!match(.before, "2026-09-30", type: .datetime, .none))
        #expect(!match(.after, "2026-09-30", type: .datetime, .none))
    }

    @Test("before / after a bare date are whole local days (in GMT, UTC days)")
    func dateDays() throws {
        let midnight = try #require(StoreTimestamp.date(from: "2026-09-30T00:00:00.000Z"))
        #expect(match(.before, "2026-09-30", in: .gmt, .date(midnight.addingTimeInterval(-0.001))))
        #expect(!match(.before, "2026-09-30", in: .gmt, .date(midnight)))
        #expect(!match(.after, "2026-09-30", in: .gmt, .date(midnight.addingTimeInterval(1))), "still 30 Sep")
        #expect(!match(.after, "2026-09-30", in: .gmt, .date(midnight.addingTimeInterval(86400 - 0.001))))
        #expect(match(.after, "2026-09-30", in: .gmt, .date(midnight.addingTimeInterval(86400))))
    }

    @Test("dates compare at the store's millisecond precision")
    func datePrecision() throws {
        let bound = try #require(StoreTimestamp.date(from: "2026-09-30T00:00:00.000Z"))
        // 0.2 ms after the bound is the bound once stored: not after it, and inside a between that ends on it.
        let cell = TableFilterValue.date(bound.addingTimeInterval(0.0002))
        #expect(!match(.after, "2026-09-30T00:00:00Z", in: .gmt, cell))
        #expect(match(.between, "2026-09-29T00:00:00Z", "2026-09-30T00:00:00Z", in: .gmt, cell))
    }

    @Test("between is inclusive and takes its ends in either order; bare dates include the whole last day")
    func dateBetween() throws {
        let start = try #require(StoreTimestamp.date(from: "2026-09-01T00:00:00.000Z"))
        let end = try #require(StoreTimestamp.date(from: "2026-09-30T00:00:00.000Z"))
        let (first, last) = ("2026-09-01T00:00:00Z", "2026-09-30T00:00:00Z")
        #expect(match(.between, first, last, in: .gmt, .date(start)))
        #expect(match(.between, last, first, in: .gmt, .date(end)))
        #expect(!match(.between, first, last, in: .gmt, .date(end.addingTimeInterval(1))))
        #expect(match(.between, "2026-09-01", "2026-09-30", in: .gmt, .date(end.addingTimeInterval(86399))))
        #expect(!match(.between, "2026-09-01", "2026-09-30", in: .gmt, .date(end.addingTimeInterval(86400))))
        #expect(!match(.between, "2026-09-01", "2026-09-30", type: .datetime, .none))
    }

    @Test("last 24 h / last 7 d count back from the injected now, with no upper bound")
    func dateRecent() {
        let day: TimeInterval = 86400
        #expect(match(.last24Hours, type: .datetime, .date(now.addingTimeInterval(-day))))
        #expect(!match(.last24Hours, type: .datetime, .date(now.addingTimeInterval(-day - 1))))
        #expect(match(.last24Hours, type: .datetime, .date(now.addingTimeInterval(3600))), "future, as in SQL")
        #expect(match(.last7Days, type: .datetime, .date(now.addingTimeInterval(-7 * day))))
        #expect(!match(.last7Days, type: .datetime, .date(now.addingTimeInterval(-7 * day - 1))))
        #expect(!match(.last24Hours, type: .datetime, .none))
    }

    @Test("an unreadable date matches nothing")
    func dateInvalid() {
        #expect(!match(.before, "yesterday", type: .datetime, .date(now)))
        #expect(!match(.after, "2026-9-3", type: .datetime, .date(now)))
        #expect(!match(.between, "2026-09-01", "soon", type: .datetime, .date(now)))
    }

    // MARK: Columns and lists of filters

    @Test("an operator the type does not offer, or an unknown column, matches nothing")
    func mismatched() {
        #expect(!match(.contains, "1", type: .number, .number(1)))
        #expect(!match(.keyExists, "a", type: .json, .text("{}")))
        let columns = [TableFilterColumn(id: "name", title: "Name", type: .text)]
        let unknown = RowFilter(column: "gone", op: .isEmpty)
        #expect(!TableFilterMatcher.matchesAll([unknown], columns: columns, now: now) { _ in .none })
    }

    @Test("filters AND; none keeps every row in its order")
    func anded() {
        let columns = [
            TableFilterColumn(id: "name", title: "Name", type: .text),
            TableFilterColumn(id: "n", title: "N", type: .number),
        ]
        let rows = [("alpha", 1.0), ("beta", 2.0), ("alpine", 3.0)]
        let value: ((String, Double), String) -> TableFilterValue = { row, column in
            column == "name" ? .text(row.0) : .number(row.1)
        }
        let both = [
            RowFilter(column: "name", op: .startsWith, value: "al"), RowFilter(column: "n", op: .gt, value: "1"),
        ]
        #expect(TableFilterMatcher.filter(rows, by: both, columns: columns, now: now, value: value).map(\.0)
            == ["alpine"])
        #expect(TableFilterMatcher.filter(rows, by: [], columns: columns, now: now, value: value).map(\.0)
            == ["alpha", "beta", "alpine"])
    }

    // MARK: Editor validation

    @Test("the editor refuses an unreadable number or date in FlowStore's words; text and booleans always apply")
    func problems() {
        let rows = TableFilterColumn(id: "rows", title: "Rows", type: .number)
        let created = TableFilterColumn(id: "created", title: "Created", type: .datetime)
        let name = TableFilterColumn(id: "name", title: "Name", type: .text)
        let flag = TableFilterColumn(id: "flag", title: "Flag", type: .boolean)
        #expect(TableFilterMatcher.problem(with: RowFilter(column: "rows", op: .gt, value: "abc"), column: rows)
            == "“abc” is not a number (filter on Rows).")
        #expect(TableFilterMatcher.problem(with: RowFilter(column: "rows", op: .gt, value: "3"), column: rows) == nil)
        #expect(TableFilterMatcher.problem(
            with: RowFilter(column: "rows", op: .between, value: "1", secondValue: "x"), column: rows
        ) == "“x” is not a number (filter on Rows).")
        #expect(TableFilterMatcher.problem(
            with: RowFilter(column: "created", op: .before, value: "soon"), column: created
        ) == "“soon” is not a date (2026-09-30 or ISO-8601) (filter on Created).")
        #expect(TableFilterMatcher.problem(with: RowFilter(column: "created", op: .last7Days), column: created) == nil)
        #expect(TableFilterMatcher.problem(
            with: RowFilter(column: "created", op: .last7Days, value: "stale"), column: created
        ) == nil, "a value the operator does not take is ignored")
        #expect(TableFilterMatcher.problem(with: RowFilter(column: "name", op: .equals), column: name) == nil)
        #expect(TableFilterMatcher.problem(with: RowFilter(column: "flag", op: .isTrue), column: flag) == nil)
    }

    @Test("the editor's placeholders per type are the Data table's")
    func placeholders() {
        #expect(TableFilterEditor.placeholder(for: .number) == "42")
        #expect(TableFilterEditor.placeholder(for: .datetime) == "2026-09-30 or ISO-8601")
        #expect(TableFilterEditor.placeholder(for: .text) == "text")
        #expect(TableFilterEditor.placeholder(for: .json) == "key")
    }

    @Test("a Data grid column's type is its header menu's first line (D-170); section columns have none")
    func gridColumnTypeCaption() {
        #expect(TableFilterColumn(GridColumn(name: "watts", type: .number)).typeCaption == "Number column")
        #expect(TableFilterColumn(GridColumn(name: "room", type: .text)).typeCaption == "Text column")
        #expect(TableFilterColumn(GridColumn(name: "on", type: .boolean)).typeCaption == "Boolean column")
        #expect(TableFilterColumn(GridColumn(name: "at", type: .datetime)).typeCaption == "Date and time column")
        #expect(TableFilterColumn(GridColumn(name: "data", type: .json)).typeCaption == "JSON column")
        #expect(TableFilterColumn(id: "name", title: "Name", type: .text).typeCaption == nil)
    }

    @Test("a Data grid column keeps its menu line and monospace chip; upsert edits in place")
    func gridColumnAndUpsert() {
        let column = TableFilterColumn(GridColumn(name: "room", type: .text))
        #expect(column.menuTitle == "room  \(DataFormat.typeTag(.text))")
        #expect(column.isIdentifier && column.title == "room")
        var filters = [RowFilter(column: "a", op: .isEmpty), RowFilter(column: "b", op: .isEmpty)]
        var edited = filters[0]
        edited.op = .isNotEmpty
        filters.upsert(edited)
        #expect(filters.map(\.op) == [.isNotEmpty, .isEmpty])
        filters.upsert(RowFilter(column: "c", op: .isEmpty))
        filters.remove(id: edited.id)
        #expect(filters.map(\.column) == ["b", "c"])
    }

    @Test("no-match titles name the search, the filters or both")
    func noMatch() {
        #expect(SectionNoMatch.title(plural: "tables", search: "door", hasFilters: false) == "No tables match “door”")
        #expect(SectionNoMatch.title(plural: "tables", search: "door", hasFilters: true)
            == "No tables match “door” and the filters")
        #expect(SectionNoMatch.title(plural: "tables", search: " ", hasFilters: true) == "No tables match the filters")
    }
}
