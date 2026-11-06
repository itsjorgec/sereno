// TableHeaderMenuState — everything a header menu stages before Apply (D-106; mockup 07 `openHeaderMenu`), pure:
// the column's condition (text and numbers: an operator and a value; dates: a quick range or From / To; JSON: "Has
// key"), the value checklist (`TableValueSelection`), the keyboard highlight, and what Apply turns them into. The
// view (`TableHeaderMenu`) only renders it and forwards gestures.
//
// Apply replaces every filter the table has on this column with at most two: the condition, then the list ("is any
// of" / "is none of"), keeping the ids of the filters they replace so the chips keep their place. Clear removes all
// of them. A staged condition narrows the checklist at once (it is one of the list's "other filters").

import FlowStore
import Foundation

/// The condition part of a header menu.
struct TableHeaderCondition: Equatable {
    /// Text and number conditions: the operator (`nil` = "None", text only) and its values.
    var op: RowFilter.Operator?
    var value = ""
    var secondValue = ""
    /// Dates: a quick range (`today`, `last24Hours`, `last7Days`, `last30Days`), or From / To.
    var range: RowFilter.Operator?
    var from = ""
    var to = ""

    /// The operators of the Condition popup: the column's type's, without the list operators (the checklist is
    /// the list) and, for dates, without the quick ranges (they are buttons).
    static func operators(for type: ColumnType) -> [RowFilter.Operator] {
        RowFilter.Operator.operators(for: type).filter { !$0.takesValueList }
    }

    /// The quick ranges of a date column, in button order, and their titles.
    static let quickRanges: [(op: RowFilter.Operator, title: String)] = [
        (.today, "Today"), (.last24Hours, "Last 24 hours"), (.last7Days, "Last 7 days"), (.last30Days, "Last 30 days"),
    ]

    /// The menu over the column's current condition (`nil`: none set).
    init(type: ColumnType, filter: RowFilter?) {
        switch type {
        case .datetime:
            if let filter {
                setDates(from: filter)
            }
        case .json:
            op = .keyExists
            value = filter?.value ?? ""
        case .number:
            op = filter?.op ?? .ge
            value = filter?.value ?? ""
            secondValue = filter?.secondValue ?? ""
        case .text:
            op = filter?.op
            value = filter?.value ?? ""
        case .boolean:
            op = filter?.op
        }
    }

    /// From / To or the quick range of a date condition the table already has.
    private mutating func setDates(from filter: RowFilter) {
        switch filter.op {
        case .today, .last24Hours, .last7Days, .last30Days: range = filter.op
        case .between:
            from = filter.value
            to = Self.dayOfEnd(filter.secondValue) ?? filter.secondValue
        case .after: from = Self.dayAfterEnd(filter.value) ?? filter.value
        case .before: to = Self.dayBeforeStart(filter.value) ?? filter.value
        default: break
        }
    }

    /// The staged filter, or `nil` when nothing is staged (no operator, or a value still empty); a value the column
    /// cannot read is a `problem` instead.
    func filter(column: String, type: ColumnType, id: UUID = UUID()) -> RowFilter? {
        if type == .datetime {
            return dateFilter(column: column, id: id)
        }
        guard let op else { return nil }
        let values = [value, secondValue].prefix(op.valueCount).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !values.contains(where: \.isEmpty) else { return nil }
        // Text keeps its value as typed (spaces matter to "is"); numbers are trimmed.
        let first = type == .text ? value : values.first ?? ""
        return RowFilter(id: id, column: column, op: op, value: first, secondValue: values.dropFirst().first ?? "")
    }

    private func dateFilter(column: String, id: UUID) -> RowFilter? {
        if let range {
            return RowFilter(id: id, column: column, op: range)
        }
        let start = from.trimmingCharacters(in: .whitespaces)
        let end = to.trimmingCharacters(in: .whitespaces)
        switch (start.isEmpty, end.isEmpty) {
        case (true, true):
            return nil
        case (false, false):
            return RowFilter(id: id, column: column, op: .between, value: start, secondValue: Self.endOfDay(end))
        case (false, true):
            // From alone: from that day's start on (strictly after the end of the day before).
            let bound = RowListSQL.isDayKey(start) ? Self.endOfDay(Self.day(start, plus: -1)) : start
            return RowFilter(id: id, column: column, op: .after, value: bound)
        case (true, false):
            // To alone: up to the end of that day (strictly before the next day's midnight).
            return RowFilter(
                id: id,
                column: column,
                op: .before,
                value: RowListSQL.isDayKey(end)
                    ? Self.day(end, plus: 1) : end
            )
        }
    }

    /// Why the staged condition cannot apply, or `nil`.
    func problem(type: ColumnType) -> String? {
        switch type {
        case .number:
            guard let op else { return nil }
            for text in [value, secondValue].prefix(op.valueCount) {
                let trimmed = text.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty, TableFilterMatcher.number(trimmed) == nil {
                    return "“\(trimmed)” is not a number."
                }
            }
            return nil
        case .datetime:
            guard range == nil else { return nil }
            let start = from.trimmingCharacters(in: .whitespaces)
            let end = to.trimmingCharacters(in: .whitespaces)
            for text in [start, end] where !text.isEmpty && TableFilterMatcher.date(text) == nil {
                return "Enter dates as YYYY-MM-DD."
            }
            if !start.isEmpty, !end.isEmpty, let first = TableFilterMatcher.date(start),
               let last = TableFilterMatcher.date(Self.endOfDay(end)), first > last
            {
                return "From is after To."
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: Day bounds (the store's date rule: a bare day is midnight UTC)

    static let endOfDaySuffix = "T23:59:59.999Z"

    /// A day's last millisecond, so "between" and "to" include the whole of `To`; any other text as written.
    static func endOfDay(_ text: String) -> String {
        RowListSQL.isDayKey(text) ? text + endOfDaySuffix : text
    }

    /// `2026-11-06T23:59:59.999Z` → `2026-11-06`.
    static func dayOfEnd(_ text: String) -> String? {
        guard text.hasSuffix(endOfDaySuffix) else { return nil }
        let day = String(text.prefix(10))
        return RowListSQL.isDayKey(day) && text.count == 10 + endOfDaySuffix.count ? day : nil
    }

    /// An "after" bound that ends a day → the next day (what From shows).
    static func dayAfterEnd(_ text: String) -> String? {
        dayOfEnd(text).map { day($0, plus: 1) }
    }

    /// A "before" bound that is a day's midnight → the day before (what To shows).
    static func dayBeforeStart(_ text: String) -> String? {
        let day = String(text.prefix(10))
        guard RowListSQL.isDayKey(day), text == day || text == day + "T00:00:00.000Z" else { return nil }
        return Self.day(day, plus: -1)
    }

    static func day(_ key: String, plus days: Int) -> String {
        guard let date = TableFilterMatcher.date(key) else { return key }
        return RowListSQL.dayKey(of: date.addingTimeInterval(TimeInterval(days) * 86400))
    }
}

/// A row the arrow keys can highlight: a sort row, a date quick range, "Select all" or a value.
enum TableHeaderMenuItem: Hashable {
    case sort(ascending: Bool)
    case range(RowFilter.Operator)
    case all
    case value(String?)
}

/// What a menu gesture asks the table to do.
enum TableHeaderMenuAction: Equatable {
    case none
    case sort(ascending: Bool)
    /// Replace this column's filters with these (empty removes them all).
    case apply([RowFilter])
}

struct TableHeaderMenuState: Equatable {
    let column: TableFilterColumn
    /// The column can sort (the menu shows its two sort rows).
    let canSort: Bool
    /// The column takes filters (a query result only sorts).
    let canFilter: Bool
    /// The table's filters on this column when the menu opened.
    let ownFilters: [RowFilter]
    var condition: TableHeaderCondition
    var selection: TableValueSelection
    /// The arrow keys' highlight; `nil` while typing.
    private(set) var highlight: TableHeaderMenuItem?

    init(column: TableFilterColumn, filters: [RowFilter], canSort: Bool, canFilter: Bool = true) {
        self.column = column
        self.canSort = canSort
        self.canFilter = canFilter
        let own = filters.filter { $0.column == column.id }
        ownFilters = own
        condition = TableHeaderCondition(type: column.type, filter: own.first { !$0.op.takesValueList })
        selection = TableValueSelection(type: column.type, filter: own.first { $0.op.takesValueList })
    }

    var hasChecklist: Bool {
        canFilter && column.type != .json
    }

    /// The condition as staged now, for the checklist's "other filters" and for Apply.
    var stagedCondition: RowFilter? {
        let id = ownFilters.first { !$0.op.takesValueList }?.id ?? UUID()
        return condition.filter(column: column.id, type: column.type, id: id)
    }

    /// What the value source is asked: the table's other columns' filters plus the staged condition.
    func valueQuery(tableFilters: [RowFilter]) -> TableValueQuery {
        let others = tableFilters.filter { $0.column != column.id }
        let staged = condition.problem(type: column.type) == nil ? stagedCondition : nil
        return TableValueQuery(
            column: column.id, search: selection.term, otherFilters: others + (staged.map { [$0] } ?? [])
        )
    }

    var problem: String? {
        condition.problem(type: column.type)
    }

    var canApply: Bool {
        canFilter && problem == nil && !(hasChecklist && selection.isEmptyOutcome)
    }

    /// The filters Apply sets on this column: the staged condition, then the list.
    var appliedFilters: [RowFilter] {
        var result: [RowFilter] = []
        if let stagedCondition {
            result.append(stagedCondition)
        }
        guard hasChecklist else { return result }
        let id = ownFilters.first { $0.op.takesValueList }?.id ?? UUID()
        switch selection.outcome {
        case .all: break
        case let .anyOf(values): result.append(RowFilter(id: id, column: column.id, op: .isAnyOf, values: values))
        case let .noneOf(values): result.append(RowFilter(id: id, column: column.id, op: .isNoneOf, values: values))
        }
        return result
    }

    // MARK: Gestures

    func apply() -> TableHeaderMenuAction {
        canApply ? .apply(appliedFilters) : .none
    }

    /// Toggles a quick range (a second press clears it) and empties From / To.
    mutating func pickRange(_ op: RowFilter.Operator) {
        condition.range = condition.range == op ? nil : op
        condition.from = ""
        condition.to = ""
    }

    mutating func setTerm(_ text: String) {
        selection.setTerm(text)
        highlight = nil
    }

    // MARK: Keyboard (↑ ↓ move, Space ticks, ↩ acts on a sort row or a range, else applies)

    /// The rows ↑ ↓ visit, top to bottom.
    var items: [TableHeaderMenuItem] {
        var items: [TableHeaderMenuItem] = []
        if canSort {
            items += [.sort(ascending: true), .sort(ascending: false)]
        }
        guard canFilter else { return items }
        if column.type == .datetime {
            items += TableHeaderCondition.quickRanges.map { .range($0.op) }
        }
        if hasChecklist {
            items.append(.all)
            items += selection.entries.map { .value($0.value) }
        }
        return items
    }

    /// ↑ (-1) or ↓ (+1). The first press lands on "Select all" (or the first row when there is none).
    mutating func move(_ delta: Int) {
        let rows = items
        guard !rows.isEmpty else { return }
        guard let highlight, let index = rows.firstIndex(of: highlight) else {
            highlight = rows.contains(.all) ? .all : rows[0]
            return
        }
        self.highlight = rows[min(max(0, index + delta), rows.count - 1)]
    }

    /// Space: ticks the highlighted "Select all" or value (or presses a highlighted range). Returns whether it took
    /// the press (otherwise the space is typed into the search).
    mutating func space() -> Bool {
        switch highlight {
        case .all?: selection.toggleAll()
        case let .value(key)?: selection.toggle(key)
        case let .range(op)?: pickRange(op)
        default: return false
        }
        return true
    }

    /// ↩: a highlighted sort row sorts, a highlighted range is pressed; anything else applies.
    mutating func submit() -> TableHeaderMenuAction {
        switch highlight {
        case let .sort(ascending)?: return .sort(ascending: ascending)
        case let .range(op)?:
            pickRange(op)
            return .none
        default: return apply()
        }
    }

    // MARK: Words

    /// "Sort A → Z" / "Sort Z → A", "smallest first" / "largest first", "oldest first" / "newest first".
    static func sortTitle(ascending: Bool, type: ColumnType) -> String {
        let words = switch type {
        case .number: ("smallest first", "largest first")
        case .datetime: ("oldest first", "newest first")
        case .boolean: ("false first", "true first")
        case .text, .json: ("A → Z", "Z → A")
        }
        return "Sort " + (ascending ? words.0 : words.1)
    }
}
