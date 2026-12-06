// TableFilterColumn — what a filterable column is for the shared filter controls (D-103): its id (the value
// `RowFilter.column` holds), the title the editor and chips show, and its `ColumnType`, which picks the operators
// (`RowFilter.Operator.operators(for:)`). The Data grid and every section table declare their columns with it.
// `TableFilterValue` is one row's value for one column, as the in-memory matcher reads it.

import FlowStore
import Foundation

struct TableFilterColumn: Identifiable, Hashable, Sendable {
    /// What `RowFilter.column` holds: a Data grid column's name, or a section table's stable column key.
    let id: String
    /// The column as the chip names it: the header's title, or a Data grid column's name.
    let title: String
    let type: ColumnType
    /// The Column menu's line: the title, or for a Data grid column "name  type tag".
    let menuTitle: String
    /// The value field's placeholder; `nil` uses the type's (`TableFilterEditor.placeholder(for:)`).
    let placeholder: String?
    /// A Data grid column: an identifier, so its chip shows the column (and a raw value) in monospace.
    let isIdentifier: Bool
    /// The header menu's first line, quiet ("Number column"): a Data grid column's type, which its header no longer
    /// shows (D-170); `nil` draws no line (the section tables).
    let typeCaption: String?

    init(
        id: String, title: String, type: ColumnType, menuTitle: String? = nil, placeholder: String? = nil,
        isIdentifier: Bool = false, typeCaption: String? = nil
    ) {
        self.id = id
        self.title = title
        self.type = type
        self.menuTitle = menuTitle ?? title
        self.placeholder = placeholder
        self.isIdentifier = isIdentifier
        self.typeCaption = typeCaption
    }

    /// A Data grid column, shown as the Data table always showed it ("name  type tag" in the Filter editor's Column
    /// menu, monospace chips), with its type as the header menu's first line (D-170).
    init(_ column: GridColumn) {
        self.init(
            id: column.name, title: column.name, type: column.type, menuTitle: "\(column.name)  \(column.typeTag)",
            isIdentifier: true, typeCaption: DataFormat.typeCaption(column.type)
        )
    }
}

/// One row's value for one column, as `TableFilterMatcher` compares it. `none` is SQL's NULL.
enum TableFilterValue: Sendable, Hashable {
    case none
    case text(String)
    /// A cell that lists several texts (a device's capabilities or readings): a positive operator matches when any
    /// one matches, a negative one ("is not", "is empty") when none does; an empty list is `none`.
    case texts([String])
    /// A cell that lists several things, filtered two ways (D-106): the conditions ("contains 75%") read `texts`, as
    /// written in the cell, and the value checklist ticks by `keys` (a device's Controls and Readings tick by
    /// capability name). An empty `keys` is the "(Empty)" entry.
    case list(texts: [String], keys: [String])
    case number(Double)
    case boolean(Bool)
    case date(Date)

    /// `text`, or `none` for `nil`.
    static func text(_ value: String?) -> TableFilterValue {
        value.map { .text($0) } ?? .none
    }

    /// `date`, or `none` for `nil`.
    static func date(_ value: Date?) -> TableFilterValue {
        value.map { .date($0) } ?? .none
    }

    /// The value's entries in a value checklist (`RowFilter.values` keys, `RowListSQL`): `nil` is "(Empty)" (NULL or
    /// empty text); a number in its shortest form, a boolean `true` / `false`, a date its local day in `timeZone`
    /// (SQL's `'localtime'` in the app); a list cell one entry per item key. A value of another kind than `type` reads
    /// as written.
    func listKeys(type: ColumnType, timeZone: TimeZone = .current) -> [String?] {
        func entries(_ items: [String]) -> [String?] {
            items.isEmpty ? [nil] : items.map { $0.isEmpty ? nil : $0 }
        }
        return switch self {
        case .none: [nil]
        case let .text(text): entries([text])
        case let .texts(texts): entries(texts)
        case let .list(_, keys): entries(keys)
        case let .number(number): [RowListSQL.numberKey(number)]
        case let .boolean(flag): [flag ? "true" : "false"]
        case let .date(date): [RowListSQL.dayKey(of: date, timeZone: timeZone)]
        }
    }
}

extension [RowFilter] {
    /// Adds `filter`, or replaces the one with its id (an edited chip keeps its place).
    mutating func upsert(_ filter: RowFilter) {
        if let index = firstIndex(where: { $0.id == filter.id }) {
            self[index] = filter
        } else {
            append(filter)
        }
    }

    mutating func remove(id: UUID) {
        removeAll { $0.id == id }
    }
}
