// SectionGridKeys — the keyboard and click rules of `SectionGrid`, pure so they are tested without a view.
// Stops are what ↑ ↓ visit: every row, each open row's nested rows right under it (per-row expansion, D-135), then the
// closing group's header (a stop of its own, D-84), then the group's rows while it is open. ↩ opens a row or a nested
// row and toggles the group; → / ← open and close an expandable row (← on a nested row moves to its row first) and the
// group (← on a row inside it moves to its header); Space toggles the group only; Home / End and ⌥↑ / ⌥↓ jump. ⎋ and
// typing are left to the section.

import Foundation

/// A place the keyboard can stop on.
enum SectionGridStop<ID: Hashable>: Hashable {
    case row(ID)
    case groupHeader
    /// A nested row under an open row (D-135): the row's id and the nested row's own id.
    case detail(ID, String)

    var rowID: ID? {
        if case let .row(id) = self {
            return id
        }
        return nil
    }
}

/// The keys `SectionGrid` takes while it has focus.
enum SectionGridKey: Sendable, Hashable {
    case up
    case down
    case home
    case end
    case left
    case right
    case returnKey
    case space
}

/// What a key does.
enum SectionGridCommand<ID: Hashable>: Hashable {
    case select(SectionGridStop<ID>)
    case open(ID)
    case setGroupExpanded(Bool)
    /// Opens or closes one row's nested table (D-135).
    case setExpanded(ID, Bool)
    /// ↩ on a nested row.
    case openDetail(ID, String)
}

/// What the keys need to know about per-row expansion (D-135): which rows can open and which are open.
struct SectionGridExpansionState<ID: Hashable> {
    var expandable: Set<ID>
    var expanded: Set<ID>
}

enum SectionGridKeys {
    /// The stops in display order.
    /// - Parameters:
    ///   - details: the nested rows' ids of each open row; a row not in it has none showing.
    static func stops<ID: Hashable>(
        main: [ID], groupRows: [ID]?, groupExpanded: Bool, details: [ID: [String]] = [:]
    ) -> [SectionGridStop<ID>] {
        func withDetails(_ ids: [ID]) -> [SectionGridStop<ID>] {
            ids.flatMap { id in
                [SectionGridStop.row(id)] + (details[id] ?? []).map { SectionGridStop.detail(id, $0) }
            }
        }
        var stops = withDetails(main)
        if let groupRows {
            stops.append(.groupHeader)
            if groupExpanded {
                stops += withDetails(groupRows)
            }
        }
        return stops
    }

    /// The command for `key` with `current` selected, or `nil` when the key is not the grid's to take.
    /// - Parameters:
    ///   - groupRows: the closing group's row ids, `nil` when the table has no group.
    static func command<ID: Hashable>(
        _ key: SectionGridKey, current: SectionGridStop<ID>?, stops: [SectionGridStop<ID>],
        groupRows: Set<ID>? = nil, groupExpanded: Bool = false, expansion: SectionGridExpansionState<ID>? = nil
    ) -> SectionGridCommand<ID>? {
        switch key {
        case .down, .up, .home, .end:
            return move(key, current: current, stops: stops)
        case .returnKey, .space, .right, .left:
            if let current, stops.contains(current),
               let command = expansionCommand(key, current: current, expansion: expansion)
            {
                return command
            }
            return disclosure(key, current: current, stops: stops, groupRows: groupRows, groupExpanded: groupExpanded)
        }
    }

    /// → ← ↩ on an expandable row or a nested row (D-135); `nil` leaves the key to the group rules.
    private static func expansionCommand<ID: Hashable>(
        _ key: SectionGridKey, current: SectionGridStop<ID>, expansion: SectionGridExpansionState<ID>?
    ) -> SectionGridCommand<ID>? {
        switch current {
        case let .detail(parent, child):
            return switch key {
            case .returnKey: .openDetail(parent, child)
            case .left: .select(.row(parent))
            default: nil
            }
        case let .row(id):
            guard let expansion, expansion.expandable.contains(id) else { return nil }
            let isOpen = expansion.expanded.contains(id)
            return switch key {
            case .right where !isOpen: .setExpanded(id, true)
            case .left where isOpen: .setExpanded(id, false)
            default: nil
            }
        case .groupHeader:
            return nil
        }
    }

    /// ↑ ↓ Home End: a new selection, or `nil` at the ends.
    private static func move<ID: Hashable>(
        _ key: SectionGridKey, current: SectionGridStop<ID>?, stops: [SectionGridStop<ID>]
    ) -> SectionGridCommand<ID>? {
        guard let first = stops.first, let last = stops.last else { return nil }
        let index = current.flatMap { stops.firstIndex(of: $0) }
        switch key {
        case .down:
            guard let index else { return .select(first) }
            return index + 1 < stops.count ? .select(stops[index + 1]) : nil
        case .up:
            guard let index else { return .select(last) }
            return index > 0 ? .select(stops[index - 1]) : nil
        case .home:
            return current == first ? nil : .select(first)
        default:
            return current == last ? nil : .select(last)
        }
    }

    /// ↩ Space → ←: open a row, or open and close the group.
    private static func disclosure<ID: Hashable>(
        _ key: SectionGridKey, current: SectionGridStop<ID>?, stops: [SectionGridStop<ID>],
        groupRows: Set<ID>?, groupExpanded: Bool
    ) -> SectionGridCommand<ID>? {
        guard let current, stops.contains(current) else { return nil }
        let onHeader = current == .groupHeader
        switch key {
        case .returnKey:
            if let id = current.rowID {
                return .open(id)
            }
            return .setGroupExpanded(!groupExpanded)
        case .space:
            return onHeader ? .setGroupExpanded(!groupExpanded) : nil
        case .right:
            return onHeader && !groupExpanded ? .setGroupExpanded(true) : nil
        default:
            if onHeader {
                return groupExpanded ? .setGroupExpanded(false) : nil
            }
            if let id = current.rowID, groupRows?.contains(id) == true {
                return .select(.groupHeader)
            }
            return nil
        }
    }
}

/// Turns clicks on rows into select / open by the table's activation. A double click is two clicks on the same row
/// within `interval`; a third click starts over. Kept by the grid across evaluations (a reference it owns).
struct SectionGridClickTracker<ID: Hashable> {
    enum Outcome: Equatable {
        case select
        case selectAndOpen
    }

    var interval: TimeInterval = DesignTokens.Metrics.SectionGridLook.doubleClickInterval
    private var last: (id: ID, time: TimeInterval)?

    init(interval: TimeInterval = DesignTokens.Metrics.SectionGridLook.doubleClickInterval) {
        self.interval = interval
    }

    mutating func click(_ id: ID, at time: TimeInterval, activation: SectionGridActivation) -> Outcome {
        switch activation {
        case .singleClick:
            last = nil
            return .selectAndOpen
        case .doubleClick:
            if let last, last.id == id, time - last.time <= interval {
                self.last = nil
                return .selectAndOpen
            }
            last = (id, time)
            return .select
        }
    }
}
