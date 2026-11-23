// QuickFilterTests — "Filter for …" / "Exclude …" on a right-clicked cell (D-141): the lines a cell offers and the
// filters each one leaves, for every column type, list cells, an existing checklist filter and the cases that offer
// nothing.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("Quick filter (D-141)")
struct QuickFilterTests {
    private let room = TableFilterColumn(id: "room", title: "Room", type: .text)
    private let rows = TableFilterColumn(id: "rows", title: "Rows", type: .number)
    private let reachable = TableFilterColumn(id: "reachable", title: "Reachable", type: .boolean)
    private let seen = TableFilterColumn(id: "lastSeen", title: "Last seen", type: .datetime)
    private let controls = TableFilterColumn(id: "controls", title: "Controls", type: .text)
    private let gmt = TimeZone.gmt
    private let days = DayLabelFormat(locale: Locale(identifier: "en_US"))

    private func items(
        _ column: TableFilterColumn, _ value: TableFilterValue, filters: [RowFilter] = [], canFilter: Bool = true,
        label: String? = nil
    ) -> [QuickFilterItem] {
        QuickFilter.items(
            column: column, value: value, filters: filters, canFilter: canFilter, label: label, timeZone: gmt,
            dayLabels: days
        )
    }

    /// The filter a line adds at the end, as (column, operator, value, second value, values).
    private func added(_ item: QuickFilterItem?) -> RowFilter? {
        item?.filters.last
    }

    private func expect(
        _ filter: RowFilter?,
        _ expected: RowFilter,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let filter else {
            Issue.record("no filter", sourceLocation: sourceLocation)
            return
        }
        #expect(QuickFilter.same(filter, expected), "\(filter) ≠ \(expected)", sourceLocation: sourceLocation)
    }

    @Test("a text cell filters for and excludes its exact text")
    func text() {
        let lines = items(room, .text("Hallway"))
        #expect(lines.map(\.title) == ["Filter for “Hallway”", "Exclude “Hallway”"])
        #expect(lines.map(\.kind) == [.filterFor, .exclude])
        #expect(lines.allSatisfy { $0.submenuTitle == nil })
        expect(added(lines.first), RowFilter(column: "room", op: .equals, value: "Hallway"))
        expect(added(lines.last), RowFilter(column: "room", op: .notEquals, value: "Hallway"))
    }

    @Test("the other columns' filters stay, in order, before the new one")
    func keepsOtherFilters() {
        let other = RowFilter(column: "type", op: .equals, value: "Light")
        let lines = items(room, .text("Hallway"), filters: [other])
        #expect(lines.first?.filters.count == 2)
        #expect(lines.first?.filters.first == other)
    }

    @Test("a number cell uses = and ≠ with the number's shortest form")
    func number() {
        let lines = items(rows, .number(12))
        #expect(lines.map(\.title) == ["Filter for “12”", "Exclude “12”"])
        expect(added(lines.first), RowFilter(column: "rows", op: .eq, value: "12"))
        expect(added(lines.last), RowFilter(column: "rows", op: .ne, value: "12"))
        expect(added(items(rows, .number(21.5)).first), RowFilter(column: "rows", op: .eq, value: "21.5"))
    }

    @Test("a boolean cell filters for its value and excludes it with the opposite")
    func boolean() {
        let yes = items(reachable, .boolean(true))
        expect(added(yes.first), RowFilter(column: "reachable", op: .isTrue))
        expect(added(yes.last), RowFilter(column: "reachable", op: .isFalse))
        let no = items(reachable, .boolean(false))
        #expect(no.map(\.title) == ["Filter for “false”", "Exclude “false”"])
        expect(added(no.first), RowFilter(column: "reachable", op: .isFalse))
        expect(added(no.last), RowFilter(column: "reachable", op: .isTrue))
    }

    @Test("a date cell filters for its local day and offers no Exclude")
    func date() throws {
        let date = try Date("2026-11-06T18:30:00Z", strategy: .iso8601)
        let lines = items(seen, .date(date))
        #expect(lines.count == 1)
        #expect(lines.first?.kind == .filterFor)
        #expect(lines.first?.title == "Filter for “\(days.label(forDayKey: "2026-11-06") ?? "")”")
        expect(
            added(lines.first),
            RowFilter(column: "lastSeen", op: .onDays, value: "2026-11-06", secondValue: "2026-11-06")
        )
    }

    @Test("the day is the local day of the time zone given")
    func dateTimeZone() throws {
        let date = try Date("2026-11-07T02:00:00Z", strategy: .iso8601)
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        let lines = QuickFilter.items(column: seen, value: .date(date), filters: [], timeZone: chicago, dayLabels: days)
        #expect(lines.first?.filters.last?.value == "2026-11-06")
    }

    @Test("an empty text cell is empty / is not empty")
    func emptyText() {
        for value in [TableFilterValue.none, .text("")] {
            let lines = items(room, value)
            #expect(lines.map(\.title) == ["Filter for empty cells", "Exclude empty cells"])
            expect(added(lines.first), RowFilter(column: "room", op: .isEmpty))
            expect(added(lines.last), RowFilter(column: "room", op: .isNotEmpty))
        }
    }

    @Test("an empty cell of a column without is empty uses the (Empty) entry of its checklist")
    func emptyOtherTypes() {
        for column in [rows, reachable, seen] {
            let lines = items(column, .none)
            #expect(lines.count == 2)
            expect(added(lines.first), RowFilter(column: column.id, op: .isAnyOf, values: [nil]))
            expect(added(lines.last), RowFilter(column: column.id, op: .isNoneOf, values: [nil]))
        }
    }

    @Test("a value of another kind than its column is ticked as written")
    func mismatchedKind() {
        let lines = items(seen, .text("soon"))
        expect(added(lines.first), RowFilter(column: "lastSeen", op: .isAnyOf, values: ["soon"]))
        expect(added(lines.last), RowFilter(column: "lastSeen", op: .isNoneOf, values: ["soon"]))
    }

    @Test("a cell that lists several values offers Filter for per item key in a submenu, and no Exclude")
    func listCell() {
        let value = TableFilterValue.list(texts: ["Brightness 75%", "Power On"], keys: ["Brightness", "Power"])
        let lines = items(controls, value)
        #expect(lines.map(\.kind) == [.filterFor, .filterFor])
        #expect(lines.map(\.submenuTitle) == ["“Brightness”", "“Power”"])
        #expect(lines.map(\.title) == ["Filter for “Brightness”", "Filter for “Power”"])
        expect(added(lines.first), RowFilter(column: "controls", op: .isAnyOf, values: ["Brightness"]))
        #expect(QuickFilter.submenuTitle == "Filter for")
    }

    @Test("a list cell with one item is one line, not a submenu; texts tick by text; repeats count once")
    func listCellShapes() {
        let single = items(controls, .list(texts: ["Brightness 75%"], keys: ["Brightness"]))
        #expect(single.map(\.title) == ["Filter for “Brightness”"])
        #expect(single.first?.submenuTitle == nil)
        let texts = items(controls, .texts(["Humidity", "Temperature", "Humidity"]))
        #expect(texts.map(\.submenuTitle) == ["“Humidity”", "“Temperature”"])
        expect(added(texts.last), RowFilter(column: "controls", op: .isAnyOf, values: ["Temperature"]))
    }

    @Test("an empty list cell is an empty cell")
    func emptyListCell() {
        let lines = items(controls, .list(texts: [], keys: []))
        #expect(lines.map(\.title) == ["Filter for empty cells", "Exclude empty cells"])
    }

    @Test("Filter for narrows an existing is any of to the one value, in place")
    func narrowsAnyOf() {
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["Hallway", "Attic"])
        let other = RowFilter(column: "type", op: .equals, value: "Light")
        let lines = items(room, .text("Hallway"), filters: [list, other])
        let result = lines.first { $0.kind == .filterFor }?.filters
        #expect(result?.count == 2)
        #expect(result?.first?.id == list.id)
        #expect(result?.first?.op == .isAnyOf)
        #expect(result?.first?.values == ["Hallway"])
        #expect(result?.last == other)
    }

    @Test("Exclude unticks the value from is any of")
    func excludeFromAnyOf() {
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["Hallway", "Attic"])
        let result = items(room, .text("Hallway"), filters: [list]).first { $0.kind == .exclude }?.filters
        #expect(result?.count == 1)
        #expect(result?.first?.id == list.id)
        #expect(result?.first?.values == ["Attic"])
    }

    @Test("with is none of, Exclude adds the value and Filter for turns it into is any of that value")
    func noneOf() {
        let list = RowFilter(column: "room", op: .isNoneOf, values: ["Attic"])
        let lines = items(room, .text("Hallway"), filters: [list])
        let exclude = lines.first { $0.kind == .exclude }?.filters
        #expect(exclude?.first?.op == .isNoneOf)
        #expect(exclude?.first?.values == ["Attic", "Hallway"])
        let filterFor = lines.first { $0.kind == .filterFor }?.filters
        #expect(filterFor?.first?.id == list.id)
        #expect(filterFor?.first?.op == .isAnyOf)
        #expect(filterFor?.first?.values == ["Hallway"])
    }

    @Test("a list cell's Filter for narrows the column's checklist too")
    func listCellNarrowsAnyOf() {
        let list = RowFilter(column: "controls", op: .isAnyOf, values: ["Brightness", "Power"])
        let value = TableFilterValue.list(texts: ["Brightness 75%", "Power On"], keys: ["Brightness", "Power"])
        let lines = items(controls, value, filters: [list])
        #expect(lines.count == 2)
        #expect(lines.last?.filters == [RowFilter(id: list.id, column: "controls", op: .isAnyOf, values: ["Power"])])
    }

    @Test("a line that would change nothing is left out")
    func duplicates() {
        let present = RowFilter(column: "room", op: .equals, value: "Hallway")
        #expect(items(room, .text("Hallway"), filters: [present]).map(\.kind) == [.exclude])
        let excluded = RowFilter(column: "room", op: .notEquals, value: "Hallway")
        #expect(items(room, .text("Hallway"), filters: [excluded]).map(\.kind) == [.filterFor])
        let narrowed = RowFilter(column: "room", op: .isAnyOf, values: ["Hallway"])
        #expect(items(room, .text("Hallway"), filters: [narrowed]).map(\.kind) == [.exclude])
        let unlisted = RowFilter(column: "room", op: .isAnyOf, values: ["Attic"])
        #expect(items(room, .text("Hallway"), filters: [unlisted]).map(\.kind) == [.filterFor])
        let none = RowFilter(column: "room", op: .isNoneOf, values: ["Hallway"])
        #expect(items(room, .text("Hallway"), filters: [none]).map(\.kind) == [.filterFor])
        let day = RowFilter(column: "lastSeen", op: .onDays, value: "2026-11-06", secondValue: "2026-11-06")
        let noon = Date(timeIntervalSince1970: 1_793_966_400) // 2026-11-06T12:00:00Z
        #expect(items(seen, .date(noon), filters: [day]).isEmpty)
    }

    @Test("a long value keeps both ends in the menu line; the filter keeps it whole")
    func longTitles() {
        let long = String(repeating: "a", count: 30) + String(repeating: "b", count: 30)
        let line = items(room, .text(long)).first
        let quoted = "“" + String(repeating: "a", count: 20) + "…" + String(repeating: "b", count: 19) + "”"
        #expect(line?.title == "Filter for \(quoted)")
        #expect(line?.filters.last?.value == long)
        #expect(QuickFilter.truncated("short") == "short")
        #expect(QuickFilter.truncated(String(repeating: "x", count: 40)).count == 40)
        #expect(QuickFilter.truncated(String(repeating: "x", count: 41)).count == 40)
    }

    @Test("a label replaces the value in the line but not in the filter")
    func label() {
        let lines = items(room, .text("custom(0000-ABCD)"), label: "Fan speed")
        #expect(lines.first?.title == "Filter for “Fan speed”")
        #expect(lines.first?.filters.last?.value == "custom(0000-ABCD)")
    }

    @Test("an identifier column quotes the raw value as its chip does")
    func identifier() {
        let column = TableFilterColumn(GridColumn(name: "door", type: .text))
        #expect(column.isIdentifier)
        #expect(items(column, .text("front_door")).first?.title == "Filter for “front_door”")
    }

    @Test("a query result and a JSON column offer nothing")
    func nothing() {
        #expect(items(room, .text("Hallway"), canFilter: false).isEmpty)
        let json = TableFilterColumn(id: "data", title: "data", type: .json)
        #expect(items(json, .text("{}")).isEmpty)
    }

    @Test("a Data grid cell reads as the SQL reads its column")
    func dataGridValues() throws {
        #expect(QuickFilter.value(of: .null, type: .text) == TableFilterValue.none)
        #expect(QuickFilter.value(of: .string("Attic"), type: .text) == .text("Attic"))
        #expect(QuickFilter.value(of: .number(3), type: .number) == .number(3))
        #expect(QuickFilter.value(of: .number(3), type: .text) == .text("3"))
        #expect(QuickFilter.value(of: .string("4.5"), type: .number) == .number(4.5))
        #expect(QuickFilter.value(of: .bool(true), type: .boolean) == .boolean(true))
        #expect(QuickFilter.value(of: .number(0), type: .boolean) == .boolean(false))
        #expect(QuickFilter.value(of: .string("true"), type: .boolean) == .boolean(true))
        let date = try Date("2026-11-06T18:30:00Z", strategy: .iso8601)
        #expect(QuickFilter.value(of: .string("2026-11-06T18:30:00Z"), type: .datetime) == .date(date))
        #expect(QuickFilter.value(of: .string("soon"), type: .datetime) == .text("soon"))
        #expect(QuickFilter.value(of: .number(1), type: .datetime) == nil)
        #expect(QuickFilter.value(of: .array([]), type: .text) == nil)
        #expect(QuickFilter.value(of: .object([:]), type: .json) == nil)
    }

    @Test("a section table's cell offers lines only for its filter columns")
    @MainActor
    func sectionGridQuickFilter() {
        let quick = SectionGridQuickFilter<String>(
            columns: [room], value: { row, _ in .text(row) }, filters: .constant([])
        )
        #expect(quick.items("Hallway", column: "room").map(\.title) == ["Filter for “Hallway”", "Exclude “Hallway”"])
        #expect(quick.items("Hallway", column: "builtIn").isEmpty)
    }
}
