// SectionGridKeys — the keyboard and click rules of `SectionGrid`, pure so they are tested without a view.
// Stops are what ↑ ↓ visit: every row, then the closing group's header (a stop of its own, D-84), then the group's rows
// while it is open. ↩ opens a row and toggles the group; → / ← open and close the group (← on a row inside it moves
// to its header first); Space toggles the group; Home / End and ⌥↑ / ⌥↓ jump. ⎋ and typing are left to the section.

import Foundation

/// A place the keyboard can stop on.
enum SectionGridStop<ID: Hashable>: Hashable {
    case row(ID)
    case groupHeader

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
}

enum SectionGridKeys {
    /// The stops in display order.
    static func stops<ID: Hashable>(
        main: [ID], groupRows: [ID]?, groupExpanded: Bool
    ) -> [SectionGridStop<ID>] {
        var stops = main.map(SectionGridStop.row)
        if let groupRows {
            stops.append(.groupHeader)
            if groupExpanded {
                stops += groupRows.map(SectionGridStop.row)
            }
        }
        return stops
    }

    /// The command for `key` with `current` selected, or `nil` when the key is not the grid's to take.
    /// - Parameters:
    ///   - groupRows: the closing group's row ids, `nil` when the table has no group.
    static func command<ID: Hashable>(
        _ key: SectionGridKey, current: SectionGridStop<ID>?, stops: [SectionGridStop<ID>],
        groupRows: Set<ID>? = nil, groupExpanded: Bool = false
    ) -> SectionGridCommand<ID>? {
        switch key {
        case .down, .up, .home, .end:
            move(key, current: current, stops: stops)
        case .returnKey, .space, .right, .left:
            disclosure(key, current: current, stops: stops, groupRows: groupRows, groupExpanded: groupExpanded)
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
