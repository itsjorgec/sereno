// TableHeaderMenuStateTests — the header menu as staged before Apply (D-106): conditions per type, what Apply and
// Clear set, the checklist's query, the keyboard, the sort wording, and where the menu opens.

import CoreGraphics
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Header menu state (D-106)")
struct TableHeaderMenuStateTests {
    private static let room = TableFilterColumn(id: "room", title: "room", type: .text, isIdentifier: true)
    private static let value = TableFilterColumn(id: "value", title: "value", type: .number, isIdentifier: true)
    private static let time = TableFilterColumn(id: "time", title: "time", type: .datetime, isIdentifier: true)
    private static let data = TableFilterColumn(id: "data", title: "data", type: .json, isIdentifier: true)

    private static let list = TableValueList(
        items: [TableValueItem(value: "Den", count: 4), TableValueItem(value: "Kitchen", count: 7)],
        distinctCount: 2, isCapped: false, rowCount: 11
    )

    private func state(
        _ column: TableFilterColumn, filters: [RowFilter] = [], canSort: Bool = true
    ) -> TableHeaderMenuState {
        var state = TableHeaderMenuState(column: column, filters: filters, canSort: canSort)
        state.selection.setList(Self.list)
        return state
    }

    // MARK: Apply and Clear

    @Test("Apply with nothing staged removes the column's filters; Clear removes them too")
    func applyNothing() {
        let old = RowFilter(column: "room", op: .contains, value: "it")
        var menu = state(Self.room, filters: [old])
        menu.condition.op = nil
        #expect(menu.apply() == .apply([]))
        #expect(!menu.ownFilters.isEmpty, "Clear is on while the column has filters")
    }

    @Test("Apply sets the condition, then the list, keeping the ids of the filters they replace")
    func applyBoth() throws {
        let condition = RowFilter(column: "room", op: .contains, value: "e")
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["Den"])
        let other = RowFilter(column: "value", op: .gt, value: "3")
        var menu = state(Self.room, filters: [other, condition, list])
        guard case let .apply(filters) = menu.apply() else {
            Issue.record("Apply is on")
            return
        }
        try #require(filters.count == 2)
        #expect(filters[0].id == condition.id && filters[0].op == .contains && filters[0].value == "e")
        #expect(filters[1].id == list.id && filters[1].values == ["Den"])
        menu.selection.toggle("Kitchen")
        #expect(menu.appliedFilters.count == 1, "every value ticked: the list filter goes")
    }

    @Test("an all-unticked list turns Apply off; Clear stays available")
    func applyOff() {
        var menu = state(Self.room)
        menu.selection.toggleAll()
        #expect(!menu.canApply)
        #expect(menu.apply() == .none)
    }

    @Test("the checklist's query: the other columns' filters plus the staged condition, never this column's own")
    func valueQuery() {
        let mine = RowFilter(column: "room", op: .isAnyOf, values: ["Den"])
        let other = RowFilter(column: "value", op: .gt, value: "3")
        var menu = state(Self.room, filters: [mine, other])
        #expect(menu.valueQuery(tableFilters: [mine, other]).otherFilters == [other])
        menu.condition.op = .startsWith
        menu.condition.value = "K"
        let query = menu.valueQuery(tableFilters: [mine, other])
        #expect(query.otherFilters.count == 2)
        #expect(query.otherFilters.last?.op == .startsWith && query.otherFilters.last?.column == "room")
        menu.setTerm("ki")
        #expect(menu.valueQuery(tableFilters: []).search == "ki")
    }

    // MARK: Conditions

    @Test("text: None stages nothing, a value-less operator stages itself, a typed value keeps its spaces")
    func textCondition() {
        var menu = state(Self.room)
        #expect(menu.condition.op == nil && menu.stagedCondition == nil)
        menu.condition.op = .isEmpty
        #expect(menu.stagedCondition?.op == .isEmpty)
        menu.condition.op = .equals
        #expect(menu.stagedCondition == nil, "an empty value is no condition")
        menu.condition.value = " Den "
        #expect(menu.stagedCondition?.value == " Den ")
        #expect(TableHeaderCondition.operators(for: .text).contains(.contains))
        #expect(!TableHeaderCondition.operators(for: .text).contains(.isAnyOf), "the checklist is the list")
    }

    @Test("numbers: ≥ by default, trimmed, between needs both ends, a non-number is a problem")
    func numberCondition() {
        var menu = state(Self.value)
        #expect(menu.condition.op == .ge)
        menu.condition.value = " 12 "
        #expect(menu.stagedCondition?.value == "12")
        menu.condition.op = .between
        #expect(menu.stagedCondition == nil)
        menu.condition.secondValue = "20"
        #expect(menu.stagedCondition?.secondValue == "20")
        menu.condition.value = "abc"
        #expect(menu.problem == "“abc” is not a number.")
        #expect(!menu.canApply)
        #expect(menu.valueQuery(tableFilters: []).otherFilters.isEmpty, "a broken condition does not narrow the list")
    }

    @Test("dates: a quick range is a condition; a second press clears it; typing a date clears it")
    func quickRanges() {
        var menu = state(Self.time)
        menu.pickRange(.today)
        #expect(menu.stagedCondition?.op == .today)
        menu.pickRange(.today)
        #expect(menu.stagedCondition == nil)
        menu.pickRange(.last30Days)
        #expect(menu.stagedCondition?.op == .last30Days)
        #expect(TableHeaderCondition.quickRanges.map(\.title) == [
            "Today", "Last 24 hours", "Last 7 days", "Last 30 days",
        ])
    }

    private static let american = Locale(identifier: "en_US")

    @Test("dates: From / To are whole local days (on), either end open, and reopen as typed")
    func fromTo() {
        var menu = state(Self.time)
        menu.condition.from = "2026-11-01"
        menu.condition.to = "2026-11-06"
        let both = menu.condition.filter(column: "time", type: .datetime, locale: Self.american)
        #expect(both?.op == .onDays && both?.value == "2026-11-01" && both?.secondValue == "2026-11-06")
        menu.condition.to = ""
        let from = menu.condition.filter(column: "time", type: .datetime, locale: Self.american)
        #expect(from?.op == .onDays && from?.value == "2026-11-01" && from?.secondValue == "")
        menu.condition.from = ""
        menu.condition.to = "11/6/2026"
        let to = menu.condition.filter(column: "time", type: .datetime, locale: Self.american)
        #expect(to?.op == .onDays && to?.value == "" && to?.secondValue == "2026-11-06", "typed as written in the US")
        for filter in [both, from, to].compactMap(\.self) {
            let reopened = TableHeaderCondition(type: .datetime, filter: filter)
            #expect(reopened.filter(column: "time", type: .datetime, id: filter.id) == filter)
        }
        menu.condition.to = ""
        #expect(menu.stagedCondition == nil, "nothing typed: no condition")
    }

    @Test("dates: an unreadable day says so under the field; From after To is refused")
    func dateProblems() {
        var menu = state(Self.time)
        menu.condition.from = "2026-13-01"
        #expect(menu.condition.problem(type: .datetime, locale: Self.american)
            == "“2026-13-01” is not a date. Type a day such as 2026-11-06 or 11/6/2026.")
        #expect(menu.stagedCondition == nil && !menu.canApply)
        menu.condition.from = "2026-11-7"
        menu.condition.to = "2026-11-06"
        #expect(menu.problem == "From is after To.")
        #expect(!menu.canApply)
        menu.condition.to = "2026-11-07"
        #expect(menu.problem == nil, "one day: From and To the same")
        #expect(menu.stagedCondition?.value == "2026-11-07" && menu.stagedCondition?.secondValue == "2026-11-07")
    }

    @Test("dates: an older condition (before, after, between) is kept, not turned into days")
    func olderDateConditionsKept() {
        let before = RowFilter(column: "time", op: .before, value: "2026-11-06")
        var menu = state(Self.time, filters: [before])
        #expect(menu.condition.from.isEmpty && menu.condition.to.isEmpty)
        #expect(menu.keptFilters == [before])
        #expect(menu.keptNote == "1 more condition on this column, edit it in Filter.")
        menu.pickRange(.today)
        guard case let .apply(filters) = menu.apply() else {
            Issue.record("Apply is on")
            return
        }
        #expect(filters.map(\.op) == [.today, .before])
        #expect(filters[1] == before)
    }

    @Test("JSON: Has key only, no checklist, no sort rows in the keyboard order")
    func json() {
        var menu = TableHeaderMenuState(column: Self.data, filters: [], canSort: false)
        #expect(!menu.hasChecklist)
        menu.condition.value = "flow"
        #expect(menu.apply() == .apply([RowFilter(
            id: menu.stagedCondition?.id ?? UUID(), column: "data", op: .keyExists, value: "flow"
        )]) || menu.appliedFilters.first?.op == .keyExists)
        #expect(menu.items.isEmpty)
    }

    @Test("a query result's menu only sorts")
    func sortOnly() {
        let menu = TableHeaderMenuState(column: Self.room, filters: [], canSort: true, canFilter: false)
        #expect(menu.items == [.sort(ascending: true), .sort(ascending: false)])
        #expect(!menu.canApply)
    }

    // MARK: Keyboard

    @Test("↓ starts on Select all, moves through values, stops at the ends; Space ticks; ↩ applies")
    func keyboard() {
        var menu = state(Self.room)
        menu.move(1)
        #expect(menu.highlight == .all)
        menu.move(1)
        #expect(menu.highlight == .value(TableValueKey("Den")))
        let ticked = menu.space()
        #expect(ticked)
        #expect(menu.selection.outcome == .noneOf(["Den"]))
        menu.move(1)
        menu.move(1)
        #expect(menu.highlight == .value(TableValueKey("Kitchen")), "the last row holds")
        for _ in 0 ..< 6 {
            menu.move(-1)
        }
        #expect(menu.highlight == .sort(ascending: true))
        let typed = menu.space()
        #expect(!typed, "Space on a sort row types a space")
        let sorted = menu.submit()
        #expect(sorted == .sort(ascending: true))
        menu.setTerm("k")
        #expect(menu.highlight == nil, "typing leaves the list")
        let applied = menu.submit()
        guard case .apply = applied else {
            Issue.record("↩ in the search applies")
            return
        }
    }

    @Test("dates: the quick ranges are in the arrow order and ↩ presses one")
    func dateKeys() {
        var menu = state(Self.time)
        #expect(menu.items.prefix(6) == [
            .sort(ascending: true), .sort(ascending: false), .range(.today), .range(.last24Hours),
            .range(.last7Days), .range(.last30Days),
        ])
        menu.move(-1)
        #expect(menu.highlight == .all)
        menu.move(-1)
        let pressed = menu.submit()
        #expect(pressed == .none)
        #expect(menu.condition.range == .last30Days)
    }

    @Test("sort wording per type")
    func sortWords() {
        #expect(TableHeaderMenuState.sortTitle(ascending: true, type: .text) == "Sort A → Z")
        #expect(TableHeaderMenuState.sortTitle(ascending: false, type: .text) == "Sort Z → A")
        #expect(TableHeaderMenuState.sortTitle(ascending: true, type: .number) == "Sort smallest first")
        #expect(TableHeaderMenuState.sortTitle(ascending: false, type: .datetime) == "Sort newest first")
    }
}

@Suite("Header menu placement (D-106, the owner's correction 2)")
struct TableHeaderMenuPlacementTests {
    private let width = DesignTokens.Metrics.HeaderMenu.width

    @Test("right-aligned to the button where there is room, flipped to the column's leading edge where not")
    func alignment() {
        #expect(TableHeaderMenuPlacement.alignment(
            buttonMaxX: 700, tableMinX: 250, menuWidth: width
        ) == .trailing)
        #expect(TableHeaderMenuPlacement.alignment(
            buttonMaxX: 250 + width, tableMinX: 250, menuWidth: width
        ) == .trailing, "exactly at the table's edge still fits")
        #expect(TableHeaderMenuPlacement.alignment(
            buttonMaxX: 420, tableMinX: 250, menuWidth: width
        ) == .leading)
    }

    @Test("the menu's trailing edge is the button's, under the header cell; flipped, its leading edge is the column's")
    func origin() {
        let bounds = CGRect(x: 240, y: 0, width: 1200, height: 800)
        let menu = CGSize(width: width, height: 400)
        let trailing = TableHeaderMenuPlacement.origin(
            button: CGRect(x: 682, y: 111, width: 18, height: 18), column: CGRect(
                x: 560,
                y: 100,
                width: 148,
                height: 40
            ),
            tableMinX: nil, menu: menu, bounds: bounds
        )
        #expect(trailing.x == 700 - width)
        #expect(trailing.y == 140 + DesignTokens.Metrics.HeaderMenu.gap, "under the header cell, never over it")
        let flipped = TableHeaderMenuPlacement.origin(
            button: CGRect(x: 380, y: 111, width: 18, height: 18), column: CGRect(
                x: 280,
                y: 100,
                width: 126,
                height: 40
            ),
            tableMinX: 270, menu: menu, bounds: bounds
        )
        #expect(flipped.x == 280)
    }

    @Test("kept inside the window sideways; a menu taller than the room stays under its header (review P9)")
    func clamped() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        let menu = CGSize(width: width, height: 400)
        let point = TableHeaderMenuPlacement.origin(
            button: CGRect(x: 380, y: 10, width: 18, height: 18), column: CGRect(x: 300, y: 0, width: 100, height: 40),
            tableMinX: 200, menu: menu, bounds: bounds
        )
        #expect(point.x == 400 - width, "flipped, then pulled back inside the right edge")
        #expect(point.y == 40 + DesignTokens.Metrics.HeaderMenu.gap, "never moved up over its own header")
        // The reviewer's case: host 300 pt tall from y 50, header bottom at y 83, a 420 pt menu.
        let probe = TableHeaderMenuPlacement.origin(
            button: CGRect(x: 700, y: 60, width: 18, height: 18), column: CGRect(x: 600, y: 55, width: 124, height: 28),
            tableMinX: 200, menu: CGSize(width: width, height: 420),
            bounds: CGRect(x: 200, y: 50, width: 900, height: 300)
        )
        #expect(probe.y >= 83, "under the header, not at y 50: \(probe)")
    }

    @Test("the value list shrinks to the room under the header, never below three rows")
    func listHeight() {
        typealias Size = DesignTokens.Metrics.HeaderMenu
        let gap = Size.gap
        #expect(TableHeaderMenuPlacement.availableHeight(top: 85, bounds: CGRect(x: 0, y: 50, width: 900, height: 300))
            == 350 - 85 - gap)
        #expect(TableHeaderMenuPlacement.availableHeight(top: 400, bounds: CGRect(x: 0, y: 0, width: 9, height: 300))
            == 0)
        // Room for everything: the usual height.
        #expect(TableHeaderMenuPlacement.listHeight(available: 700, chrome: 300) == Size.listHeight)
        // 120 pt left after a 300 pt fixed part: the list takes 120.
        #expect(TableHeaderMenuPlacement.listHeight(available: 420, chrome: 300) == 120)
        // Less than three rows left: three rows (the menu's foot then runs past the host).
        #expect(TableHeaderMenuPlacement.listHeight(available: 320, chrome: 300) == Size.minListHeight)
        #expect(Size.minListHeight == 3 * Size.rowHeight)
        // Not measured yet, or no host (the system popover): the usual height.
        #expect(TableHeaderMenuPlacement.listHeight(available: 200, chrome: 0) == Size.listHeight)
        #expect(TableHeaderMenuPlacement.listHeight(available: nil, chrome: 300) == Size.listHeight)
    }
}
