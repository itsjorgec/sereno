// GridStateTests — sort, columns, filters and paging of the Data grid (DESIGN §10 "Table view").

import FlowStore
@testable import FlowUI
import Testing

@Suite("Data grid state")
struct GridStateTests {
    private let columns = [
        GridColumn(name: "id", type: .number), GridColumn(name: "data", type: .json),
        GridColumn(name: "created_at", type: .datetime), GridColumn(name: "updated_at", type: .datetime),
        GridColumn(name: "room", type: .text, isGenerated: true),
        GridColumn(name: "temperature_c", type: .number, isGenerated: true),
    ]

    @Test("click sorts by one column and flips; ⇧-click adds, flips, then removes a secondary key")
    func sortToggling() {
        var grid = GridState()
        grid.toggleSort("room", additive: false)
        #expect(grid.sort == [RowSort(column: "room")])
        grid.toggleSort("room", additive: false)
        #expect(grid.sort == [RowSort(column: "room", ascending: false)])
        grid.toggleSort("temperature_c", additive: true)
        #expect(grid.sort.map(\.column) == ["room", "temperature_c"])
        #expect(grid.badge(for: "temperature_c") == SortBadge(ascending: true, order: 2))
        #expect(grid.badge(for: "room") == SortBadge(ascending: false, order: 1))
        grid.toggleSort("temperature_c", additive: true)
        #expect(grid.sort[1].ascending == false)
        grid.toggleSort("temperature_c", additive: true)
        #expect(grid.sort == [RowSort(column: "room", ascending: false)])
        #expect(grid.badge(for: "room") == SortBadge(ascending: false, order: nil), "one key shows no order number")
        grid.toggleSort("id", additive: false)
        #expect(grid.sort == [RowSort(column: "id")], "a plain click replaces a multi-sort")
    }

    @Test("adopt puts id, created_at, generated columns, updated_at, data in order and keeps a user order")
    func adoptOrder() {
        var grid = GridState()
        grid.adopt(columns)
        #expect(grid.columnOrder == ["id", "created_at", "room", "temperature_c", "updated_at", "data"])
        grid.move("data", by: -5)
        grid.adopt(columns + [GridColumn(name: "sensor", type: .text, isGenerated: true)])
        #expect(grid.columnOrder.first == "data")
        #expect(grid.columnOrder.last == "sensor", "a promoted column joins at the end")
    }

    @Test("hidden columns drop out; a pinned id stays first even when moved")
    func visibleColumns() {
        var grid = GridState()
        grid.adopt(columns)
        grid.setHidden("updated_at", true)
        grid.move("id", by: 2)
        #expect(grid.visibleColumns(columns).map(\.name) == ["id", "created_at", "room", "temperature_c", "data"])
        grid.pinID = false
        #expect(grid.visibleColumns(columns).map(\.name).prefix(3) == ["created_at", "room", "id"])
        #expect(!grid.isFrozen(columns[0]))
    }

    @Test("widths default per type and clamp when resized")
    func widths() {
        var grid = GridState()
        #expect(grid.width(of: columns[1]) > grid.width(of: columns[5]), "JSON starts wider than numbers")
        grid.resize("room", to: 2)
        #expect(grid.width(of: columns[4]) == DataMetrics.columnWidthRange.lowerBound)
        grid.resize("room", to: 220)
        #expect(grid.width(of: columns[4]) == 220)
    }

    @Test("page size keeps the first visible row; paging bounds follow the matching count")
    func paging() {
        var grid = GridState()
        grid.pageIndex = 3
        #expect(grid.offset == 75)
        grid.setPageSize(50)
        #expect(grid.pageIndex == 1)
        grid.setPageSize(7)
        #expect(grid.pageSize == 50, "only 25/50/100/500")
        #expect(grid.pageCount(matching: 101) == 3)
        #expect(grid.pageCount(matching: 0) == 1)
        #expect(grid.canGoForward(matching: 101))
        #expect(!grid.canGoForward(matching: 100))
        grid.pageIndex = 9
        grid.clampPage(matching: 60)
        #expect(grid.pageIndex == 1)
    }

    @Test("adding, editing and removing a filter resets to the first page")
    func filters() {
        var grid = GridState()
        grid.pageIndex = 2
        var filter = RowFilter(column: "room", op: .equals, value: "attic")
        grid.upsertFilter(filter)
        #expect(grid.pageIndex == 0)
        filter.value = "garage"
        grid.upsertFilter(filter)
        #expect(grid.filters.count == 1)
        #expect(grid.query.filters.first?.value == "garage")
        grid.removeFilter(filter.id)
        #expect(grid.query.isUnfiltered)
    }

    @Test("operators per column type, with value counts")
    func operatorsPerType() {
        #expect(RowFilter.Operator.operators(for: .boolean) == [.isTrue, .isFalse, .isAnyOf, .isNoneOf])
        #expect(RowFilter.Operator.operators(for: .json) == [.keyExists])
        #expect(RowFilter.Operator.operators(for: .number).contains(.between))
        #expect(RowFilter.Operator.between.valueCount == 2)
        #expect(RowFilter.Operator.isEmpty.valueCount == 0)
        #expect(RowFilter.Operator.ge.label == "≥")
    }
}
