// TableHeaderMenuState — everything a header menu stages before Apply (D-106; mockup 07 `openHeaderMenu`), pure:
// the column's condition (text and numbers: an operator and a value; dates: a quick range or From / To; JSON: "Has
// key"), the value checklist (`TableValueSelection`), the keyboard highlight, and what Apply turns them into. The
// view (`TableHeaderMenu`) only renders it and forwards gestures.
//
// The menu shows one condition and one list per column. Apply replaces those two with the staged ones, keeping the
// ids of the filters they replace so the chips keep their place; any other filter on the column (a second condition
// made in the Filter editor, a date condition the menu cannot show such as "before", a boolean "is true") is kept as
// it is and the menu says so ("2 more conditions on this column, edit them in Filter"). Clear removes every filter
// on the column. A staged condition and the kept ones narrow the checklist at once (they are among the list's
// "other filters"). From / To are local days ("on", `RowFilter.Operator.onDays`), read leniently
// (`TableDayInput`); an unreadable day or From after To is a problem shown under the fields.

import FlowStore
import Foundation

/// The condition part of a header menu.
struct TableHeaderCondition: Equatable {
    /// Text and number conditions: the operator (`nil` = "None", text only) and its values.
    var op: RowFilter.Operator?
    var value = ""
    var secondValue = ""
    /// Dates: a quick range (`today`, `last24Hours`, `last7Days`, `last30Days`), or From / To as typed.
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

    /// Whether the menu's condition row can show `filter` (on a column of `type`); a filter it cannot show is kept
    /// on Apply and counted in the menu's note.
    static func shows(_ filter: RowFilter, type: ColumnType) -> Bool {
        switch type {
        case .datetime: filter.op == .onDays || quickRanges.contains { $0.op == filter.op }
        case .json: filter.op == .keyExists
        case .text, .number: operators(for: type).contains(filter.op)
        case .boolean: false
        }
    }

    /// The menu over the column's current condition (`nil`: none set; it must be one `shows(_:type:)` accepts).
    init(type: ColumnType, filter: RowFilter?) {
        switch type {
        case .datetime:
            if let filter {
                if filter.op == .onDays {
                    from = filter.value
                    to = filter.secondValue
                } else {
                    range = filter.op
                }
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
            op = nil
        }
    }

    /// The staged filter, or `nil` when nothing is staged (no operator, or a value still empty); a value the column
    /// cannot read is a `problem` instead.
    func filter(column: String, type: ColumnType, id: UUID = UUID(), locale: Locale = .current) -> RowFilter? {
        if type == .datetime {
            return dateFilter(column: column, id: id, locale: locale)
        }
        guard let op else { return nil }
        let values = [value, secondValue].prefix(op.valueCount).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !values.contains(where: \.isEmpty) else { return nil }
        // Text keeps its value as typed (spaces matter to "is"); numbers are trimmed.
        let first = type == .text ? value : values.first ?? ""
        return RowFilter(id: id, column: column, op: op, value: first, secondValue: values.dropFirst().first ?? "")
    }

    /// A quick range, or From / To as whole local days ("on"); `nil` while either end is unreadable or both are
    /// empty.
    private func dateFilter(column: String, id: UUID, locale: Locale) -> RowFilter? {
        if let range {
            return RowFilter(id: id, column: column, op: range)
        }
        switch (TableDayInput.parse(from, locale: locale), TableDayInput.parse(to, locale: locale)) {
        case (.unreadable, _), (_, .unreadable), (.empty, .empty):
            return nil
        case let (start, end):
            return RowFilter(id: id, column: column, op: .onDays, value: start.key, secondValue: end.key)
        }
    }

    /// Why the staged condition cannot apply, or `nil`.
    func problem(type: ColumnType, locale: Locale = .current) -> String? {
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
            let start = TableDayInput.parse(from, locale: locale)
            let end = TableDayInput.parse(to, locale: locale)
            for input in [start, end] {
                if case let .unreadable(text) = input {
                    return TableDayInput.message(for: text, locale: locale)
                }
            }
            if case let .day(first) = start, case let .day(last) = end, first > last {
                return "From is after To."
            }
            return nil
        default:
            return nil
        }
    }
}

extension TableDayInput {
    /// The day key, or empty for an open end.
    var key: String {
        if case let .day(key) = self {
            return key
        }
        return ""
    }
}

/// A row the arrow keys can highlight: a sort row, a date quick range, "Select all" or a value.
enum TableHeaderMenuItem: Hashable {
    case sort(ascending: Bool)
    case range(RowFilter.Operator)
    case all
    /// A value, compared exactly ("Café" and "Cafe" + U+0301 are two rows).
    case value(TableValueKey)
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
    /// The column's filters the menu cannot show (a second condition, a second list, a condition its row has no
    /// place for): Apply keeps them as they are.
    let keptFilters: [RowFilter]
    /// The ids the staged condition and list carry: those of the filters the menu opened on (so they survive Apply),
    /// else ids made once when the menu opened. Fixed for the menu's life, so the value query of an unchanged menu is
    /// equal from one redraw to the next (a fresh id per read would restart the list's load on every redraw and
    /// make every answer look stale).
    private let conditionID: UUID
    private let listID: UUID
    var condition: TableHeaderCondition
    var selection: TableValueSelection
    /// The arrow keys' highlight; `nil` while typing.
    private(set) var highlight: TableHeaderMenuItem?
    /// Apply (or ↩) came while a scoped search's answer was on the way: it applies when the answer lands.
    private(set) var isApplyDeferred = false

    init(column: TableFilterColumn, filters: [RowFilter], canSort: Bool, canFilter: Bool = true) {
        self.column = column
        self.canSort = canSort
        self.canFilter = canFilter
        let own = filters.filter { $0.column == column.id }
        ownFilters = own
        let shown = own.first { !$0.op.takesValueList && TableHeaderCondition.shows($0, type: column.type) }
        // A JSON column, or a menu that only sorts, has no checklist to show a list in.
        let list = canFilter && column.type != .json ? own.first { $0.op.takesValueList } : nil
        conditionID = shown?.id ?? UUID()
        listID = list?.id ?? UUID()
        keptFilters = own.filter { $0.id != shown?.id && $0.id != list?.id }
        condition = TableHeaderCondition(type: column.type, filter: shown)
        selection = TableValueSelection(type: column.type, filter: list)
    }

    var hasChecklist: Bool {
        canFilter && column.type != .json
    }

    /// The condition as staged now, for the checklist's "other filters" and for Apply.
    var stagedCondition: RowFilter? {
        condition.filter(column: column.id, type: column.type, id: conditionID)
    }

    /// What the value source is asked: the table's other columns' filters, the column's kept filters and the
    /// staged condition.
    func valueQuery(tableFilters: [RowFilter]) -> TableValueQuery {
        let others = tableFilters.filter { $0.column != column.id }
        let staged = condition.problem(type: column.type) == nil ? stagedCondition : nil
        return TableValueQuery(
            column: column.id, search: selection.term,
            otherFilters: others + keptFilters + (staged.map { [$0] } ?? [])
        )
    }

    /// Takes a value source's answer if it answers the menu's current question; an answer to an earlier one (a
    /// search since typed further, a condition since changed) is dropped, so a slow answer never replaces a newer
    /// one. Returns whether it was taken.
    @discardableResult
    mutating func receive(_ list: TableValueList, for query: TableValueQuery, tableFilters: [RowFilter]) -> Bool {
        guard hasChecklist, query == valueQuery(tableFilters: tableFilters) else { return false }
        selection.setList(list, for: query.search)
        return true
    }

    /// "1 more condition on this column, edit it in Filter." when the column has filters the menu cannot show.
    var keptNote: String? {
        switch keptFilters.count {
        case 0: nil
        case 1: "1 more condition on this column, edit it in Filter."
        case let count: "\(count) more conditions on this column, edit them in Filter."
        }
    }

    /// Whether the condition's value field takes the keyboard when the menu opens (a number column, as the mockup
    /// draws it); otherwise "Search values" does.
    var focusesConditionValue: Bool {
        canFilter && column.type == .number
    }

    var problem: String? {
        condition.problem(type: column.type)
    }

    /// Whether Apply is on. While a scoped search's answer is on the way it is (Apply then waits for the answer);
    /// otherwise the list must tick something and a scoped search must not be capped.
    var canApply: Bool {
        guard canFilter, problem == nil else { return false }
        guard hasChecklist, !isAwaitingList else { return true }
        return !selection.isEmptyOutcome && !selection.isCappedScope
    }

    /// The checklist stages what a search answer lists, and the answer to the current search has not arrived.
    var isAwaitingList: Bool {
        hasChecklist && selection.awaitsList
    }

    /// Why Apply is off, for its tooltip.
    var applyHelp: String {
        guard hasChecklist, !isAwaitingList else { return "" }
        if selection.isCappedScope {
            return "Type more to narrow the list"
        }
        return selection.isEmptyOutcome ? "Tick at least one value" : ""
    }

    /// The filters Apply sets on this column: the staged condition, then the list, then the kept filters.
    var appliedFilters: [RowFilter] {
        var result: [RowFilter] = []
        if let stagedCondition {
            result.append(stagedCondition)
        }
        if hasChecklist {
            let id = listID
            switch selection.outcome {
            case .all: break
            case let .anyOf(values): result.append(RowFilter(id: id, column: column.id, op: .isAnyOf, values: values))
            case let .noneOf(values):
                result.append(RowFilter(id: id, column: column.id, op: .isNoneOf, values: values))
            }
        }
        return result + keptFilters
    }

    // MARK: Gestures

    /// What Apply does now: nothing while the answer to the current search is on the way (see `requestApply()`).
    func apply() -> TableHeaderMenuAction {
        canApply && !isAwaitingList ? .apply(appliedFilters) : .none
    }

    /// Apply or ↩: applies now, or, while the answer to the current search is on the way, once it lands
    /// (`takeDeferredApply()`), so a fast typist's ↩ applies what was typed, never the list shown before.
    mutating func requestApply() -> TableHeaderMenuAction {
        if isAwaitingList, canApply {
            isApplyDeferred = true
            return .none
        }
        isApplyDeferred = false
        return apply()
    }

    /// The deferred Apply, once the answer it waited for has been taken (`.none` when there is none, or when the
    /// answer leaves nothing to apply: the menu then stays open and says why).
    mutating func takeDeferredApply() -> TableHeaderMenuAction {
        guard isApplyDeferred, !isAwaitingList else { return .none }
        isApplyDeferred = false
        return apply()
    }

    /// Toggles a quick range (a second press clears it) and empties From / To.
    mutating func pickRange(_ op: RowFilter.Operator) {
        condition.range = condition.range == op ? nil : op
        condition.from = ""
        condition.to = ""
    }

    /// Typing again withdraws a deferred Apply: it was for the search as it stood.
    mutating func setTerm(_ text: String) {
        if text != selection.term {
            isApplyDeferred = false
        }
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
            items += selection.entries.map { .value($0.key) }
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
        case let .value(key)?: selection.toggle(key.value)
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
        default: return requestApply()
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
