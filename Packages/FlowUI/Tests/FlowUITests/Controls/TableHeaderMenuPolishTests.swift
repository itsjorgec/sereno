// TableHeaderMenuPolishTests — the header menu's second pass (D-106, 2026-11-06): local days in memory (fixed zones,
// so these run the same anywhere), typed From / To, the day search, filters the menu cannot show, stale value lists,
// where the keyboard goes when the menu closes, and exact (scalar) ticks.

import FlowStore
@testable import FlowUI
import Foundation
import SwiftUI
import Testing

@Suite("Header menu polish (D-106)")
struct TableHeaderMenuPolishTests {
    private static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt
    private static let auckland = TimeZone(identifier: "Pacific/Auckland") ?? .gmt
    private static let american = Locale(identifier: "en_US")
    private static let british = Locale(identifier: "en_GB")
    private static let german = Locale(identifier: "de_DE")

    private static func date(_ stamp: String) -> Date {
        StoreTimestamp.date(from: stamp) ?? .distantPast
    }

    private static let time = TableFilterColumn(id: "time", title: "Time", type: .datetime)
    private static let room = TableFilterColumn(id: "room", title: "Room", type: .text)
    private static let value = TableFilterColumn(id: "value", title: "Value", type: .number)
    private static let flag = TableFilterColumn(id: "flag", title: "Flag", type: .boolean)

    private static func matches(_ filter: RowFilter, _ cell: String, now: String, in zone: TimeZone) -> Bool {
        TableFilterMatcher.matches(
            filter, type: .datetime, value: .date(date(cell)), now: date(now), timeZone: zone
        )
    }

    // MARK: 1. Local days in memory

    @Test("today at 19:00 in Chicago is Chicago's day, not UTC's")
    func todayInChicago() {
        let today = RowFilter(column: "time", op: .today)
        let now = "2026-11-07T01:00:00.000Z" // 19:00 CST, 6 Nov
        #expect(Self.matches(today, "2026-11-06T15:00:00.000Z", now: now, in: Self.chicago), "09:00 on 6 Nov")
        #expect(!Self.matches(today, "2026-11-07T06:30:00.000Z", now: now, in: Self.chicago), "00:30 on 7 Nov")
        #expect(!Self.matches(today, "2026-11-06T15:00:00.000Z", now: now, in: .gmt), "UTC has moved on")
        #expect(Self.matches(today, "2026-11-07T00:30:00.000Z", now: now, in: Self.auckland))
    }

    @Test("on From / To in memory: whole local days, both included, across Chicago's change of 1 Nov")
    func onDaysInMemory() {
        let filter = RowFilter(column: "time", op: .onDays, value: "2026-10-31", secondValue: "2026-11-01")
        let now = "2026-11-06T12:00:00.000Z"
        #expect(Self.matches(filter, "2026-10-31T05:00:00.000Z", now: now, in: Self.chicago), "00:00 CDT 31 Oct")
        #expect(!Self.matches(filter, "2026-10-31T04:59:00.000Z", now: now, in: Self.chicago), "23:59 CDT 30 Oct")
        #expect(Self.matches(filter, "2026-11-02T05:59:00.000Z", now: now, in: Self.chicago), "23:59 CST 1 Nov")
        #expect(!Self.matches(filter, "2026-11-02T06:00:00.000Z", now: now, in: Self.chicago), "00:00 CST 2 Nov")
        let open = RowFilter(column: "time", op: .onDays, value: "", secondValue: "2026-11-01")
        #expect(Self.matches(open, "2020-01-01T00:00:00.000Z", now: now, in: Self.chicago))
        let none = RowFilter(column: "time", op: .onDays)
        #expect(!Self.matches(none, "2026-11-01T12:00:00.000Z", now: now, in: Self.chicago), "refused: nothing")
        #expect(TableFilterMatcher.problem(with: none, column: Self.time) != nil)
    }

    @Test("a date's checklist key and is any of are its local day")
    func localListKeys() {
        let evening = TableFilterValue.date(Self.date("2026-11-07T01:00:00.000Z"))
        #expect(evening.listKeys(type: .datetime, timeZone: Self.chicago) == ["2026-11-06"])
        #expect(evening.listKeys(type: .datetime, timeZone: .gmt) == ["2026-11-07"])
        let list = RowFilter(column: "time", op: .isAnyOf, values: ["2026-11-06"])
        #expect(TableFilterMatcher.matches(list, type: .datetime, value: evening, now: Date(), timeZone: Self.chicago))
        #expect(!TableFilterMatcher.matches(list, type: .datetime, value: evening, now: Date(), timeZone: .gmt))
    }

    @Test("last 30 days is a rolling window from now, the rule of last 7 days")
    func rollingWindows() {
        let now = "2026-11-06T18:00:00.000Z"
        for (op, days) in [(RowFilter.Operator.last7Days, 7.0), (.last30Days, 30.0)] {
            let edge = Self.date(now).addingTimeInterval(-days * 86400)
            let filter = RowFilter(column: "time", op: op)
            for zone in [Self.chicago, Self.auckland, .gmt] {
                #expect(TableFilterMatcher.matches(
                    filter, type: .datetime, value: .date(edge), now: Self.date(now), timeZone: zone
                ))
                #expect(!TableFilterMatcher.matches(
                    filter, type: .datetime, value: .date(edge.addingTimeInterval(-0.001)), now: Self.date(now),
                    timeZone: zone
                ), "\(op) ends at now − \(days) d to the millisecond, whatever the zone")
            }
        }
    }

    // MARK: 4. Typed days

    @Test("From / To read what people type: ISO with or without zeros, and the locale's numeric date")
    func dayInput() {
        struct Case {
            let text: String
            let locale: Locale
            let expected: TableDayInput
        }
        let cases = [
            Case(text: "2026-11-06", locale: Self.american, expected: .day("2026-11-06")),
            Case(text: "2026-11-6", locale: Self.american, expected: .day("2026-11-06")),
            Case(text: " 2026/11/6 ", locale: Self.british, expected: .day("2026-11-06")),
            Case(text: "11/6/2026", locale: Self.american, expected: .day("2026-11-06")),
            Case(text: "6/11/2026", locale: Self.british, expected: .day("2026-11-06")),
            Case(text: "6.11.2026", locale: Self.german, expected: .day("2026-11-06")),
            Case(text: "11/6/26", locale: Self.american, expected: .day("2026-11-06")),
            Case(text: "", locale: Self.american, expected: .empty),
            Case(text: "   ", locale: Self.american, expected: .empty),
            Case(text: "2026-02-30", locale: Self.american, expected: .unreadable("2026-02-30")),
            Case(text: "13/6/2026", locale: Self.american, expected: .unreadable("13/6/2026")),
            Case(text: "2026-11-06T10:00", locale: Self.american, expected: .unreadable("2026-11-06T10:00")),
            Case(text: "yesterday", locale: Self.american, expected: .unreadable("yesterday")),
            Case(text: "2026-11/06", locale: Self.american, expected: .unreadable("2026-11/06")),
            Case(text: "11/6/202", locale: Self.american, expected: .unreadable("11/6/202")),
        ]
        for item in cases {
            #expect(
                TableDayInput.parse(item.text, locale: item.locale) == item.expected,
                "“\(item.text)” in \(item.locale.identifier)"
            )
        }
        #expect(TableDayInput.example(Self.american) == "11/6/2026")
        #expect(TableDayInput.example(Self.german) == "6.11.2026")
        #expect(TableDayInput.message(for: "abc", locale: Self.american)
            == "“abc” is not a date. Type a day such as 2026-11-06 or 11/6/2026.")
    }

    @Test("the Filter editor's \"on\" fields read days the same way")
    func editorDays() {
        let typed = RowFilter(column: "time", op: .onDays, value: "11/1/2026", secondValue: "2026-11-6")
        let condition = TableHeaderCondition(type: .datetime, filter: typed)
        let staged = condition.filter(column: "time", type: .datetime, id: typed.id, locale: Self.american)
        #expect(staged?.value == "2026-11-01" && staged?.secondValue == "2026-11-06")
    }

    // MARK: 5. Day search

    @Test("the day search matches what the checklist shows, and the key")
    func daySearch() {
        let format = DayLabelFormat(locale: Self.american)
        let rows = ["2026-10-30T15:00:00.000Z", "2026-11-06T15:00:00.000Z", "2026-11-07T15:00:00.000Z"]
            .map(Self.date)
        let table = TableRowValues<Date>(columns: [Self.time]) { row, _ in .date(row) }
        func days(_ search: String) -> [String?] {
            TableValueLister.values(
                rows: rows, column: Self.time, query: TableValueQuery(column: "time", search: search), now: Date(),
                table: table, timeZone: .gmt, dayLabels: format
            ).items.map(\.value)
        }
        #expect(format.label(forDayKey: "2026-11-06") == "Fri, Nov 6, 2026")
        #expect(days("nov") == ["2026-11-07", "2026-11-06"])
        #expect(days("Fri") == ["2026-11-06", "2026-10-30"])
        #expect(days("fri, nov 6") == ["2026-11-06"])
        #expect(days("2026-11") == ["2026-11-07", "2026-11-06"])
        #expect(days("oct 30") == ["2026-10-30"])
        #expect(days("dec").isEmpty)
    }

    // MARK: 6. Filters the menu cannot show

    @Test("a second condition on the column is kept on Apply and named in the menu")
    func keptConditions() throws {
        let first = RowFilter(column: "room", op: .contains, value: "it")
        let second = RowFilter(column: "room", op: .startsWith, value: "K")
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["Kitchen", "Attic"])
        let secondList = RowFilter(column: "room", op: .isNoneOf, values: ["Den"])
        let other = RowFilter(column: "value", op: .gt, value: "3")
        var menu = TableHeaderMenuState(
            column: Self.room, filters: [other, first, second, list, secondList], canSort: true
        )
        #expect(menu.keptFilters == [second, secondList])
        #expect(menu.keptNote == "2 more conditions on this column, edit them in Filter.")
        #expect(
            menu.valueQuery(tableFilters: [other, first, second, list, secondList]).otherFilters
                == [other, second, secondList, first],
            "the list follows the kept filters too"
        )
        menu.condition.value = "tt"
        menu.selection.setList(TableValueList(
            items: [TableValueItem(value: "Attic", count: 1), TableValueItem(value: "Kitchen", count: 2)],
            distinctCount: 2, isCapped: false
        ))
        guard case let .apply(filters) = menu.apply() else {
            Issue.record("Apply is on")
            return
        }
        try #require(filters.count == 4)
        #expect(filters[0].id == first.id && filters[0].value == "tt")
        #expect(filters[1].id == list.id)
        #expect(Array(filters[2...]) == [second, secondList], "kept as they were")
        #expect(TableHeaderMenuState(column: Self.room, filters: [first], canSort: true).keptNote == nil)
    }

    @Test("a boolean condition has no row in the menu, so it is kept and named")
    func keptBoolean() {
        let isTrue = RowFilter(column: "flag", op: .isTrue)
        let menu = TableHeaderMenuState(column: Self.flag, filters: [isTrue], canSort: true)
        #expect(menu.keptFilters == [isTrue])
        #expect(menu.keptNote == "1 more condition on this column, edit it in Filter.")
        #expect(menu.appliedFilters == [isTrue])
    }

    // MARK: 2. Stale answers

    @Test("an answer to an earlier question never replaces the current one; until one arrives, it is loading")
    func staleAnswers() {
        var menu = TableHeaderMenuState(column: Self.room, filters: [], canSort: true)
        #expect(menu.selection.loadingNote == "Loading values…" && menu.selection.emptyNote == nil)
        let first = menu.valueQuery(tableFilters: [])
        menu.setTerm("ki")
        let second = menu.valueQuery(tableFilters: [])
        let late = TableValueList(items: [TableValueItem(value: "Attic", count: 1)], distinctCount: 1, isCapped: false)
        let fresh = TableValueList(
            items: [TableValueItem(value: "Kitchen", count: 2)],
            distinctCount: 1,
            isCapped: false
        )
        let tookFresh = menu.receive(fresh, for: second, tableFilters: [])
        let tookLate = menu.receive(late, for: first, tableFilters: [])
        #expect(tookFresh && !tookLate, "the slow first answer arrives last and is dropped")
        #expect(menu.selection.list == fresh && menu.selection.loadingNote == nil)
        menu.condition.op = .contains
        menu.condition.value = "t"
        #expect(menu.valueQuery(tableFilters: []) == menu.valueQuery(tableFilters: []), "one question per state")
        let tookOld = menu.receive(late, for: second, tableFilters: [])
        #expect(!tookOld, "a changed condition asks a new question")
        let current = menu.valueQuery(tableFilters: [])
        let tookCurrent = menu.receive(late, for: current, tableFilters: [])
        #expect(tookCurrent)
    }

    // MARK: 3. Focus

    @Test("a number column's menu opens in its value field; text and dates in Search values")
    func openingFocus() {
        #expect(TableHeaderMenuState(column: Self.value, filters: [], canSort: true).focusesConditionValue)
        #expect(!TableHeaderMenuState(column: Self.room, filters: [], canSort: true).focusesConditionValue)
        #expect(!TableHeaderMenuState(column: Self.time, filters: [], canSort: true).focusesConditionValue)
        #expect(
            !TableHeaderMenuState(column: Self.value, filters: [], canSort: true, canFilter: false)
                .focusesConditionValue,
            "a query result's menu has no condition"
        )
    }

    @Test("closing a menu gives the keyboard back: to the table after a click, to the button after the keyboard")
    @MainActor
    func closingFocus() {
        let center = TableHeaderMenuCenter()
        func present(_ target: TableHeaderMenuCenter.FocusReturn) {
            center.present(TableHeaderMenuCenter.Presentation(
                columnID: "room", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView()),
                returnFocus: target
            ))
        }
        #expect(center.focusRequest == nil)
        present(.table)
        center.dismiss()
        #expect(center.focusRequest?.target == .table && center.openColumn == nil)
        let first = center.focusRequest
        present(.table)
        center.dismiss()
        #expect(center.focusRequest != first, "a second close is a second request")
        present(.button("room"))
        center.dismiss()
        #expect(center.focusRequest?.target == .button("room"))
        let last = center.focusRequest
        center.dismiss()
        #expect(center.focusRequest == last, "nothing open: nothing to give back")
        present(.table)
        center.dismiss(restoringFocus: false)
        #expect(center.focusRequest == last, "the table going away takes no keyboard")
    }

    // MARK: 7. Exact ticks

    @Test("Café and Cafe + U+0301 are two rows with two ticks, as in SQL")
    func exactTicks() {
        let composed = "Caf\u{E9}"
        let decomposed = "Cafe\u{301}"
        #expect(composed == decomposed, "Swift calls them equal")
        let list = TableValueList(
            items: [TableValueItem(value: composed, count: 1), TableValueItem(value: decomposed, count: 2)],
            distinctCount: 2, isCapped: false
        )
        var selection = TableValueSelection(type: .text, filter: nil)
        selection.setList(list)
        selection.toggle(composed)
        #expect(!selection.isOn(composed) && selection.isOn(decomposed))
        guard case let .noneOf(values) = selection.outcome, values.count == 1 else {
            Issue.record("one value unticked: \(selection.outcome)")
            return
        }
        #expect(values[0].map { Array($0.unicodeScalars) } == Array(composed.unicodeScalars))
        #expect(!selection.isEmptyOutcome)
        selection.toggle(decomposed)
        #expect(selection.isEmptyOutcome, "both unticked: nothing would pass")
        var plain = TableValueSelection(type: .text, ticked: [decomposed])
        plain.setList(list)
        #expect(plain.isOn(decomposed) && !plain.isOn(composed))
        #expect(Set(list.items.map(\.key)).count == 2, "two row identities in the checklist")
        #expect(TableHeaderMenuItem.value(TableValueKey(composed)) != .value(TableValueKey(decomposed)))
    }
}
