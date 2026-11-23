// QuickFilter — "Filter for …" and "Exclude …" on a right-clicked cell (D-141), Excel's "Filter by Selected Cell's
// Value". Given the cell's column, its value as the filters read it (`TableFilterValue`) and the table's filters, it
// works out the menu lines and the filters each one leaves when chosen; the views only draw them (`QuickFilterMenu`)
// and hand the result to the table's model. Pure, UIKit-free and tested directly (`QuickFilterTests`).
//
// The rules: text "is" / "is not", a number "=" / "≠", a boolean "is true" / "is false" (Exclude the opposite), a date
// its local day ("on", no Exclude), an empty cell "is empty" / "is not empty" (a value list of "(Empty)" on a column
// whose type has no "is empty"), a value of another kind than its column the checklist's "is any of" / "is none of".
// A cell that lists several values (a device's Controls) offers "Filter for" per item by its checklist key, and no
// Exclude. A column that already has a checklist filter ("is any of" / "is none of", D-106) has that list edited
// instead of a second condition added; a line that would change nothing is left out.

import FlowEngine
import FlowStore
import Foundation

/// One line of a cell's quick filter menu.
struct QuickFilterItem: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case filterFor
        case exclude
    }

    let kind: Kind
    /// The menu line: `Filter for “Hallway”`.
    let title: String
    /// The line inside the "Filter for" submenu of a cell that lists several values (`“Brightness”`); `nil` for a line
    /// of the menu itself.
    let submenuTitle: String?
    /// The table's filters once the line is chosen.
    let filters: [RowFilter]
}

enum QuickFilter {
    /// The longest quoted value a menu line shows; longer values keep both ends around an ellipsis.
    static let titleLimit = 40
    /// The submenu of a cell that lists several values.
    static let submenuTitle = "Filter for"

    /// The quick filter lines for one cell of `column` holding `value`, under the table's `filters`. `label` is the
    /// cell's text when it reads otherwise than its value's key (a custom capability's alias); `canFilter` false (a
    /// query result) and a JSON column give none. Days are local days in `timeZone`.
    static func items(
        column: TableFilterColumn, value: TableFilterValue, filters: [RowFilter], canFilter: Bool = true,
        label: String? = nil, timeZone: TimeZone = .current, dayLabels: DayLabelFormat = TableValueLabel.days
    ) -> [QuickFilterItem] {
        guard canFilter, column.type != .json else { return [] }
        let names = Names(type: column.type, dayLabels: dayLabels)
        switch value {
        case let .texts(items):
            if let keys = listKeys(items) {
                return listItems(column: column, keys: keys, filters: filters, names: names)
            }
        case let .list(_, keys):
            if let keys = listKeys(keys) {
                return listItems(column: column, keys: keys, filters: filters, names: names)
            }
        default:
            break
        }
        let keys = value.listKeys(type: column.type, timeZone: timeZone)
        let key = keys.isEmpty ? nil : keys[0]
        let shown = names.quoted(key, label: label)
        let conditions = conditions(of: value, key: key, column: column)
        var items: [QuickFilterItem] = []
        if let result = filterFor(key, condition: conditions.filterFor, column: column, filters: filters) {
            items.append(QuickFilterItem(
                kind: .filterFor, title: key == nil ? "Filter for empty cells" : "Filter for \(shown)",
                submenuTitle: nil, filters: result
            ))
        }
        if let exclude = conditions.exclude,
           let result = self.exclude(key, condition: exclude, column: column, filters: filters)
        {
            items.append(QuickFilterItem(
                kind: .exclude, title: key == nil ? "Exclude empty cells" : "Exclude \(shown)", submenuTitle: nil,
                filters: result
            ))
        }
        return items
    }

    /// A Data grid cell as the filters read it (the SQL's view of the column type): `nil` for a value no filter can
    /// name (an object or array).
    static func value(of cell: JSONValue, type: ColumnType) -> TableFilterValue? {
        switch cell {
        case .null: return TableFilterValue.none
        case .array, .object: return nil
        case let .bool(flag):
            guard type != .datetime else { return nil }
            return type == .number ? .number(flag ? 1 : 0) : .boolean(flag)
        case let .number(number):
            guard type != .datetime else { return nil }
            if type == .boolean, number == 0 || number == 1 {
                return .boolean(number == 1)
            }
            return type == .text ? .text(RowListSQL.numberKey(number)) : .number(number)
        case let .string(text):
            return value(ofText: text, type: type)
        }
    }

    /// A Data grid text cell as its column's type reads it; text that is not of that type reads as written.
    private static func value(ofText text: String, type: ColumnType) -> TableFilterValue {
        switch type {
        case .datetime:
            if let stored = TypeInference.timestamp(from: text), let date = StoreTimestamp.date(from: stored) {
                return .date(date)
            }
        case .number:
            if let number = Double(text), number.isFinite {
                return .number(number)
            }
        case .boolean:
            switch text.lowercased() {
            case "true", "1": return .boolean(true)
            case "false", "0": return .boolean(false)
            default: break
            }
        case .text, .json:
            break
        }
        return .text(text)
    }

    /// `text` cut to `titleLimit` characters, keeping both ends around "…".
    static func truncated(_ text: String, limit: Int = titleLimit) -> String {
        guard text.count > limit, limit > 1 else { return text }
        let tail = (limit - 1) / 2
        let head = limit - 1 - tail
        return String(text.prefix(head)) + "…" + String(text.suffix(tail))
    }

    // MARK: Conditions

    /// What "Filter for" and "Exclude" add when the column has no checklist filter; `exclude` is `nil` for a day.
    private static func conditions(
        of value: TableFilterValue, key: String?, column: TableFilterColumn
    ) -> (filterFor: RowFilter, exclude: RowFilter?) {
        let id = column.id
        guard let key else {
            if column.type == .text {
                return (RowFilter(column: id, op: .isEmpty), RowFilter(column: id, op: .isNotEmpty))
            }
            return (
                RowFilter(column: id, op: .isAnyOf, values: [nil]),
                RowFilter(column: id, op: .isNoneOf, values: [nil])
            )
        }
        switch (value, column.type) {
        case (.text, .text):
            return (RowFilter(column: id, op: .equals, value: key), RowFilter(column: id, op: .notEquals, value: key))
        case (.number, .number):
            return (RowFilter(column: id, op: .eq, value: key), RowFilter(column: id, op: .ne, value: key))
        case let (.boolean(flag), .boolean):
            return (
                RowFilter(column: id, op: flag ? .isTrue : .isFalse),
                RowFilter(column: id, op: flag ? .isFalse : .isTrue)
            )
        case (.date, .datetime):
            return (RowFilter(column: id, op: .onDays, value: key, secondValue: key), nil)
        default:
            return (
                RowFilter(column: id, op: .isAnyOf, values: [key]), RowFilter(column: id, op: .isNoneOf, values: [key])
            )
        }
    }

    /// The filters after "Filter for" `key`: the column's checklist narrowed to it, else `condition` added; `nil`
    /// when nothing would change.
    private static func filterFor(
        _ key: String?, condition: RowFilter, column: TableFilterColumn, filters: [RowFilter]
    ) -> [RowFilter]? {
        guard let index = checklistIndex(column, in: filters) else {
            return adding(condition, to: filters)
        }
        let list = filters[index]
        if list.op == .isAnyOf, list.values.map(TableValueKey.init) == [TableValueKey(key)] {
            return nil
        }
        var result = filters
        result[index] = RowFilter(id: list.id, column: list.column, op: .isAnyOf, values: [key])
        return result
    }

    /// The filters after "Exclude" `key`: unticked from the column's checklist ("is any of" loses it, "is none of"
    /// gains it), else `condition` added; `nil` when nothing would change.
    private static func exclude(
        _ key: String?, condition: RowFilter, column: TableFilterColumn, filters: [RowFilter]
    ) -> [RowFilter]? {
        guard let index = checklistIndex(column, in: filters) else {
            return adding(condition, to: filters)
        }
        var list = filters[index]
        let listed = list.values.contains { TableValueKey($0) == TableValueKey(key) }
        switch list.op {
        case .isAnyOf:
            guard listed else { return nil }
            list.values.removeAll { TableValueKey($0) == TableValueKey(key) }
        default:
            guard !listed else { return nil }
            list.values.append(key)
        }
        var result = filters
        result[index] = list
        return result
    }

    /// A cell that lists several values: "Filter for" per item key, in a submenu when there are several.
    private static func listItems(
        column: TableFilterColumn, keys: [String], filters: [RowFilter], names: Names
    ) -> [QuickFilterItem] {
        keys.compactMap { key in
            let condition = RowFilter(column: column.id, op: .isAnyOf, values: [key])
            guard let result = filterFor(key, condition: condition, column: column, filters: filters)
            else { return nil }
            let shown = names.quoted(key, label: nil)
            return QuickFilterItem(
                kind: .filterFor, title: "Filter for \(shown)", submenuTitle: keys.count > 1 ? shown : nil,
                filters: result
            )
        }
    }

    /// A list cell's distinct non-empty keys in the cell's order; `nil` when it lists nothing (an empty cell).
    private static func listKeys(_ items: [String]) -> [String]? {
        var seen = Set<TableValueKey>()
        let keys = items.filter { !$0.isEmpty && seen.insert(TableValueKey($0)).inserted }
        return keys.isEmpty ? nil : keys
    }

    /// The column's first checklist filter ("is any of" / "is none of"), the one its header menu edits.
    private static func checklistIndex(_ column: TableFilterColumn, in filters: [RowFilter]) -> Int? {
        filters.firstIndex { $0.column == column.id && $0.op.takesValueList }
    }

    /// `filters` with `condition` at the end, or `nil` when an identical condition is already there.
    private static func adding(_ condition: RowFilter, to filters: [RowFilter]) -> [RowFilter]? {
        guard !filters.contains(where: { same($0, condition) }) else { return nil }
        return filters + [condition]
    }

    /// Two filters that select the same rows the same way (their ids aside).
    static func same(_ lhs: RowFilter, _ rhs: RowFilter) -> Bool {
        lhs.column == rhs.column && lhs.op == rhs.op && lhs.value == rhs.value && lhs.secondValue == rhs.secondValue
            && lhs.values.map(TableValueKey.init) == rhs.values.map(TableValueKey.init)
    }

    /// How a value key reads in a menu line.
    private struct Names {
        let type: ColumnType
        let dayLabels: DayLabelFormat

        func quoted(_ key: String?, label: String?) -> String {
            let text = label ?? key.map { key in
                type == .datetime ? dayLabels.label(forDayKey: key) ?? key : key
            } ?? RowListSQL.emptyLabel
            return "“\(QuickFilter.truncated(text))”"
        }
    }
}
