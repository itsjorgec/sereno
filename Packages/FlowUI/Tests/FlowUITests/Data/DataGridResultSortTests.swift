// DataGridResultSortTests — header-click sorting of a query result and a dashboard table panel (D-102), and the
// grid metrics that follow the system table.

import CoreGraphics
import FlowEngine
import FlowStore
@testable import FlowUI
import Testing

@Suite("Data grid result sort")
struct DataGridResultSortTests {
    private let columns = ["name", "value"]

    private func rows(_ values: [JSONValue]) -> [[JSONValue]] {
        values.enumerated().map { [.string("r\($0.offset)"), $0.element] }
    }

    private func sorted(_ values: [JSONValue], ascending: Bool) -> [JSONValue] {
        let rows = rows(values)
        let sort = ResultSort(column: "value", ascending: ascending)
        return DataGridResultSort.order(rows, columns: columns, by: sort).map { rows[$0][1] }
    }

    @Test("click sorts ascending, the same header again descending, another header ascending")
    func toggling() {
        let first = ResultSort.toggled(nil, column: "value")
        #expect(first == ResultSort(column: "value", ascending: true))
        let second = ResultSort.toggled(first, column: "value")
        #expect(second == ResultSort(column: "value", ascending: false))
        #expect(ResultSort.toggled(second, column: "value").ascending)
        #expect(ResultSort.toggled(second, column: "name") == ResultSort(column: "name", ascending: true))
    }

    @Test("the badge shows on the key's column only, with no order number")
    func badge() {
        let sort = ResultSort(column: "value", ascending: false)
        #expect(sort.badge(for: "value") == SortBadge(ascending: false, order: nil))
        #expect(sort.badge(for: "name") == nil)
    }

    @Test("no key, or a key whose column left the result, keeps the result's order")
    func unsorted() {
        let rows = rows([.number(3), .number(1), .number(2)])
        #expect(DataGridResultSort.order(rows, columns: columns, by: nil) == [0, 1, 2])
        let gone = ResultSort(column: "missing", ascending: true)
        #expect(DataGridResultSort.order(rows, columns: columns, by: gone) == [0, 1, 2])
        #expect(DataGridResultSort.order([], columns: columns, by: gone).isEmpty)
    }

    @Test("numbers compare numerically, not as text")
    func numbers() {
        #expect(sorted([.number(10), .number(9), .number(-1.5), .number(100)], ascending: true)
            == [.number(-1.5), .number(9), .number(10), .number(100)])
        #expect(sorted([.number(10), .number(9), .number(100)], ascending: false)
            == [.number(100), .number(10), .number(9)])
    }

    @Test("text compares case-insensitively; booleans as numbers, false first")
    func textAndBooleans() {
        #expect(sorted([.string("banana"), .string("Apple"), .string("cherry")], ascending: true)
            == [.string("Apple"), .string("banana"), .string("cherry")])
        #expect(sorted([.bool(true), .bool(false)], ascending: true) == [.bool(false), .bool(true)])
    }

    @Test("NULL sorts last in both directions")
    func nullsLast() {
        let values: [JSONValue] = [.null, .number(2), .null, .number(1)]
        #expect(sorted(values, ascending: true) == [.number(1), .number(2), .null, .null])
        #expect(sorted(values, ascending: false) == [.number(2), .number(1), .null, .null])
    }

    @Test("mixed kinds: numbers, then text, then JSON; JSON by its one-line text")
    func mixedKinds() {
        let values: [JSONValue] = [["b": 1], .string("x"), .number(5), [1, 2], .bool(true)]
        #expect(sorted(values, ascending: true) == [.bool(true), .number(5), .string("x"), [1, 2], ["b": 1]])
    }

    @Test("ties keep the result's order in both directions")
    func stable() {
        let rows: [[JSONValue]] = [["a", 1], ["b", 2], ["c", 1], ["d", 2]]
        #expect(DataGridResultSort.order(rows, columns: columns, by: ResultSort(column: "value", ascending: true))
            == [0, 2, 1, 3])
        #expect(DataGridResultSort.order(rows, columns: columns, by: ResultSort(column: "value", ascending: false))
            == [1, 3, 0, 2])
    }

    @Test("a short row reads its missing value as NULL")
    func shortRow() {
        let rows: [[JSONValue]] = [["a"], ["b", 1]]
        #expect(DataGridResultSort.order(rows, columns: columns, by: ResultSort(column: "value", ascending: true))
            == [1, 0])
    }

    @Test("rows follow the system table: 28 pt compact, one sp2 more comfortable")
    func rowHeights() {
        let row: CGFloat = DesignTokens.Metrics.TableLook.rowHeight
        let comfortable: CGFloat = row + DesignTokens.Spacing.sp2
        #expect(DataDensity.compact.rowHeight == row)
        #expect(DataDensity.comfortable.rowHeight == comfortable)
    }

    @Test("monospace for JSON only; tabular digits for ids, numbers and timestamps")
    func cellFonts() {
        #expect(GridColumn(name: "data", type: .json).isMonospaced)
        #expect(!GridColumn(name: "id", type: .number).isMonospaced)
        #expect(!GridColumn(name: "created_at", type: .datetime).isMonospaced)
        #expect(GridColumn(name: "id", type: .number).usesTabularDigits)
        #expect(GridColumn(name: "created_at", type: .datetime).usesTabularDigits)
        #expect(GridColumn(name: "kwh", type: .number).usesTabularDigits)
        #expect(!GridColumn(name: "room", type: .text).usesTabularDigits)
    }
}
