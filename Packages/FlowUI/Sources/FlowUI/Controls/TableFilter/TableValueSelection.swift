// TableValueSelection — the staging rules of the value checklist (D-106; mockup 07 `makeChecklist`), shared by the
// header menu and the Filter editor's "is any of" / "is none of". Pure; the views only render it.
//
// In the header menu the list starts with everything ticked and remembers the gesture, as Excel does:
// - unticking from "everything" stages "is none of" the unticked values (a value that appears later still passes);
// - "Select all" off, then ticking, stages "is any of" the ticked values (a later value does not pass);
// - ticking the last unticked value (or unticking the last "none of" value) is "everything" again: no filter;
// - a value search that starts from "everything" is scoped: Apply keeps only the ticked search results ("is any of"
//   those), with the hint "Apply keeps only the ticked results."; a search over a selection already made only helps
//   to find values to tick;
// - a value the other filters have since removed, but which the selection names, stays listed with 0 rows (only
//   while the list is whole: past a cap such a value may simply not be shown, so it is not listed as gone).
// A scoped search stages what its answer lists, so until the answer to the current search arrives the menu waits
// (`awaitsList`), and a scoped search whose answer is capped cannot apply (`isCappedScope`): rows of the matching
// values past the cap would silently drop out.
// In the Filter editor (`isPlain`) the condition is already chosen, so the list is a set of ticks that starts empty.
//
// A source caps its list (200): while a list is capped, or narrowed by a search, a selection never collapses to
// "everything" by ticking what is shown, since values past the cap would silently join it.
//
// Ticks are exact: the set compares keys by Unicode scalars (`TableValueKey`), as the SQL and the lists do, so
// "Café" (precomposed) and "Cafe" + a combining accent are two rows with two ticks.

import FlowStore
import Foundation

struct TableValueSelection: Equatable {
    /// Everything ticked (no list filter), only the set ticked ("is any of"), or all but the set ("is none of").
    enum Mode: Equatable {
        case all, only, except
    }

    /// The tick box state of "Select all".
    enum Check: Equatable {
        case on, off, mixed
    }

    /// What Apply stages for this column's list.
    enum Outcome: Equatable {
        /// No list filter.
        case all
        case anyOf([String?])
        case noneOf([String?])
    }

    let type: ColumnType
    let isPlain: Bool
    private(set) var mode: Mode
    private(set) var set: Set<TableValueKey>
    /// The value search, as typed.
    private(set) var term = ""
    /// The search started from "everything" (Excel's search-then-OK rule applies).
    private(set) var isScoped = false
    /// The source's latest answer for the current search.
    private(set) var list: TableValueList = .empty
    /// A first answer has arrived (until then the menu says it is loading, not "No values.").
    private(set) var isLoaded = false
    /// The value search the current list answers (`nil` before the first answer).
    private(set) var answeredTerm: String?

    /// A header menu over the column's current list filter (`nil`: everything ticked).
    init(type: ColumnType, filter: RowFilter?) {
        self.type = type
        isPlain = false
        switch filter?.op {
        case .isAnyOf?:
            mode = .only
            set = Self.keys(filter?.values ?? [])
        case .isNoneOf?:
            mode = filter?.values.isEmpty == true ? .all : .except
            set = Self.keys(filter?.values ?? [])
        default:
            mode = .all
            set = []
        }
    }

    /// The Filter editor's checklist: the ticked values of the filter being edited (empty for a new one).
    init(type: ColumnType, ticked: [String?]) {
        self.type = type
        isPlain = true
        mode = .only
        set = Self.keys(ticked)
    }

    private static func keys(_ values: [String?]) -> Set<TableValueKey> {
        Set(values.map(TableValueKey.init))
    }

    var isSearching: Bool {
        !term.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: The list

    /// The rows the checklist shows, in list order: the source's values, then (outside a search) the values the
    /// selection names that the source no longer lists, with 0 rows.
    var entries: [TableValueItem] {
        var items = list.items
        guard !isSearching, !list.isCapped, mode != .all || isPlain else { return items }
        let listed = Set(items.map(\.key))
        let gone = TableValueOrder.sorted(set.filter { !listed.contains($0) }.map(\.value), type: type)
        items += gone.map { TableValueItem(value: $0, count: 0) }
        return items
    }

    private var keys: [String?] {
        entries.map(\.value)
    }

    /// Ticking what is shown can stand for "every value" only when the list is the whole list.
    private var listIsComplete: Bool {
        !isSearching && !list.isCapped
    }

    func isOn(_ key: String?) -> Bool {
        switch mode {
        case .all: !isPlain
        case .only: set.contains(TableValueKey(key))
        case .except: !set.contains(TableValueKey(key))
        }
    }

    // MARK: Gestures

    /// Takes the source's answer to the search `term` (the current search when `nil`).
    mutating func setList(_ list: TableValueList, for term: String? = nil) {
        self.list = list
        isLoaded = true
        answeredTerm = term ?? self.term
    }

    /// A scoped search whose answer has not arrived: what is shown answers an earlier search, so Apply would stage
    /// the wrong values. The menu applies once the answer lands.
    var awaitsList: Bool {
        isScoped && isSearching && answeredTerm != term
    }

    /// A scoped search whose answer the source capped: Apply would keep only the values shown and drop the rows of
    /// the matching values past the cap, so it is refused until the search is narrowed.
    var isCappedScope: Bool {
        isScoped && isSearching && list.isCapped
    }

    /// The value search changed. Starting a search from "everything" scopes Apply to the ticked results.
    mutating func setTerm(_ text: String) {
        let was = isSearching
        term = text
        guard !isPlain else { return }
        if !was, isSearching {
            isScoped = mode == .all
        }
        if !isSearching {
            isScoped = false
        }
    }

    mutating func toggle(_ key: String?) {
        set(key, on: !isOn(key))
    }

    private mutating func set(_ value: String?, on: Bool) {
        let key = TableValueKey(value)
        if isPlain {
            if on {
                set.insert(key)
            } else {
                set.remove(key)
            }
            return
        }
        switch mode {
        case .all:
            if !on {
                mode = .except
                set = [key]
            }
        case .only:
            if on {
                set.insert(key)
            } else {
                set.remove(key)
            }
            if listIsComplete, !keys.isEmpty, keys.allSatisfy({ set.contains(TableValueKey($0)) }) {
                mode = .all
                set = []
            }
        case .except:
            if on {
                set.remove(key)
            } else {
                set.insert(key)
            }
            if set.isEmpty {
                mode = .all
            }
        }
    }

    /// "Select all" (or "Select all results" while searching): ticks the scope, or unticks it when all of it is.
    mutating func toggleAll() {
        if isSearching || isPlain {
            let scope = keys
            let allOn = !scope.isEmpty && scope.allSatisfy(isOn)
            for key in scope {
                set(key, on: !allOn)
            }
        } else if mode == .all {
            mode = .only
            set = []
        } else {
            mode = .all
            set = []
        }
    }

    // MARK: What the rows say

    var allCheck: Check {
        let scope = keys
        // Past a cap, values not shown may be ticked or not: only an empty "is any of" is known to be all off.
        if list.isCapped, !isSearching, isPlain || mode != .all {
            let shownKeys = Set(scope.map(TableValueKey.init))
            let hiddenOn = mode == .except || set.contains { !shownKeys.contains($0) }
            return scope.contains(where: isOn) || hiddenOn ? .mixed : .off
        }
        let ticked = mode == .all && !isPlain ? scope.count : scope.count(where: isOn)
        if ticked == 0 {
            return mode == .all && !isPlain ? .on : .off
        }
        return ticked == scope.count ? .on : .mixed
    }

    var allTitle: String {
        isSearching ? "Select all results" : "Select all"
    }

    /// "11 values", "8 days": how many entries the scope holds (the distinct count, past the cap too).
    var allSubtitle: String {
        let count = isSearching || list.isCapped ? list.distinctCount : keys.count
        let unit = type == .datetime ? "day" : "value"
        return "\(count.formatted()) \(unit)\(count == 1 ? "" : "s")"
    }

    /// The rows the scope holds, for the "Select all" line; `nil` for list cells.
    var allCount: Int? {
        list.rowCount
    }

    /// "Showing 200 of 1,204 values. Search to find others." when the source capped the list.
    var capNote: String? {
        guard list.isCapped else { return nil }
        let shown = list.items.count.formatted()
        let total = list.distinctCount.formatted()
        if isCappedScope {
            return "Showing \(shown) of \(total) matching values. Type more to narrow them before you apply."
        }
        return isSearching
            ? "Showing \(shown) of \(total) matching values. Type more to narrow them."
            : "Showing \(shown) of \(total) values. Search to find others."
    }

    /// The hint under a scoped search; "Searching…" while its answer is on the way.
    var scopeHint: String? {
        guard isScoped, isSearching else { return nil }
        return awaitsList ? "Searching…" : "Apply keeps only the ticked results."
    }

    /// "Loading values…" until the first answer.
    var loadingNote: String? {
        isLoaded ? nil : "Loading values…"
    }

    /// "No values." / "No value matches “x”." when the list is empty.
    var emptyNote: String? {
        guard isLoaded, entries.isEmpty else { return nil }
        let text = term.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "No values." : "No value matches “\(text)”."
    }

    // MARK: Apply

    var outcome: Outcome {
        if isPlain {
            return .anyOf(ordered(set))
        }
        if isScoped, isSearching {
            return .anyOf(keys.filter(isOn))
        }
        return switch mode {
        case .all: .all
        case .only: .anyOf(ordered(set))
        case .except: .noneOf(ordered(set))
        }
    }

    /// Nothing would pass: Apply stays off ("Tick at least one value").
    var isEmptyOutcome: Bool {
        switch outcome {
        case .all: return false
        case let .anyOf(keys): return keys.isEmpty
        case let .noneOf(values):
            let excluded = Self.keys(values)
            return listIsComplete && !keys.isEmpty && keys.allSatisfy { excluded.contains(TableValueKey($0)) }
        }
    }

    private func ordered(_ keys: Set<TableValueKey>) -> [String?] {
        TableValueOrder.sorted(keys.map(\.value), type: type)
    }
}
