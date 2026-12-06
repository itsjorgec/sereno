// NavigationHistory — the window's Back / Forward list (D-101) as a value: places, the index of the one shown, and
// the rules for recording (append, update in place, replace on a sibling move, dedupe, cap) and for moving (skip and
// drop places whose target is gone). Pure: `AppModel+Navigation.swift` decides what the current place is, whether
// a target still exists, and how a place is reopened.

import DeviceKit
import FlowEngine
import Foundation

/// The Data place: a table with its filters (and the chip words) and query mode, as they were when it was left.
struct DataPlace: Hashable, Sendable {
    let table: String
    let filters: [DataFilterPreset]
    let isQueryMode: Bool
    /// The SQL editor's text while query mode is on; `nil` outside it. Reopening the place shows this text and no
    /// result: a query is never run again by Back / Forward.
    var queryText: String?
}

/// Where the window is: a section plus what is open in it (D-101).
enum NavigationPlace: Hashable, Sendable {
    /// The Flows section with this Flow open; `nil` when none is.
    case flow(FlowID?)
    case devicesTable
    case device(DeviceID)
    case dataOverview
    case dataTable(DataPlace)
    case dashboardList
    case dashboard(Slug)
    case credentials
    /// A Docs page by id (ADR 0043 §5): every page is its own place, so Back from a page reached by Learn more
    /// returns to where the user was.
    case docs(String)
    case settings(SettingsPane)

    /// The same place, whatever its filters, query mode or pane: recording it updates the entry instead of adding one.
    func isSameLocation(as other: NavigationPlace) -> Bool {
        switch (self, other) {
        case let (.dataTable(lhs), .dataTable(rhs)): lhs.table == rhs.table
        case (.settings, .settings): true
        default: self == other
        }
    }

    /// Moving from `self` to `next` replaces the entry rather than adding one: previous / next device on a device page
    /// (a sibling move, so Back skips the devices stepped over), and the first Flow opened in a Flows section that
    /// had none (a launch restoring the remembered Flow, the next Flow after a delete).
    func isReplaced(by next: NavigationPlace) -> Bool {
        switch (self, next) {
        case (.device, .device), (.flow(nil), .flow(.some)): true
        default: false
        }
    }
}

/// The Back / Forward list of one window: in memory, at most `capacity` entries, the oldest dropped first.
struct NavigationHistory: Hashable, Sendable {
    static let capacity = 50

    /// What recording a place did.
    enum Recorded: Equatable {
        /// The place shown is the same location: its entry now holds the new filters / pane, nothing was added.
        case updated
        /// A sibling move: the shown entry was swapped for the new place.
        case replaced
        case appended
    }

    private(set) var entries: [NavigationPlace]
    /// The entry on screen.
    private(set) var index: Int

    /// A history whose only entry is `start`, the place the window opened on.
    init(start: NavigationPlace) {
        entries = [start]
        index = 0
    }

    var current: NavigationPlace {
        entries[index]
    }

    /// Records the place now on screen. Any change of location clears the forward list, except a fall-back: when the
    /// shown entry's target is gone (`isAvailable` refuses it: a device page whose device left the Home bounced to the
    /// table), the window did not go anywhere, so the dead entry is dropped and the place shown takes its spot
    /// (merged with a neighbour that is the same location), Forward kept.
    @discardableResult
    mutating func record(
        _ place: NavigationPlace, isAvailable: (NavigationPlace) -> Bool = { _ in true }
    ) -> Recorded {
        if place.isSameLocation(as: current) {
            entries[index] = place
            return .updated
        }
        if !isAvailable(current) {
            return fallBack(to: place)
        }
        entries.removeSubrange((index + 1)...)
        if current.isReplaced(by: place) {
            entries[index] = place
            return .replaced
        }
        entries.append(place)
        index += 1
        let overflow = entries.count - Self.capacity
        if overflow > 0 {
            entries.removeFirst(overflow)
            index -= overflow
        }
        return .appended
    }

    /// The shown entry is gone and `place` is what the window fell back to: drop the entry, put `place` in its spot.
    private mutating func fallBack(to place: NavigationPlace) -> Recorded {
        entries.remove(at: index)
        if index > 0, entries[index - 1].isSameLocation(as: place) {
            index -= 1
            entries[index] = place
            return .updated
        }
        if index < entries.count, entries[index].isSameLocation(as: place) {
            entries[index] = place
            return .updated
        }
        entries.insert(place, at: index)
        return .replaced
    }

    /// What Back / Forward actually reopened replaces the entry they moved to, without touching the rest: the place
    /// on screen may differ from the entry ("Flows with none open" while a Flow is open shows that Flow), and the
    /// record that follows the reopening must find the shown entry already matching, not a new visit.
    mutating func updateCurrent(_ place: NavigationPlace) {
        entries[index] = place
    }

    /// The nearest earlier place that `isAvailable` accepts, without moving.
    func backTarget(isAvailable: (NavigationPlace) -> Bool) -> NavigationPlace? {
        entries[..<index].last { isTarget($0, isAvailable) }
    }

    /// The nearest later place that `isAvailable` accepts, without moving.
    func forwardTarget(isAvailable: (NavigationPlace) -> Bool) -> NavigationPlace? {
        entries[(index + 1)...].first { isTarget($0, isAvailable) }
    }

    /// A place Back or Forward can go to: still there, and not the place already shown (two entries for one place
    /// become neighbours once the gone ones between them are dropped).
    private func isTarget(_ place: NavigationPlace, _ isAvailable: (NavigationPlace) -> Bool) -> Bool {
        isAvailable(place) && !place.isSameLocation(as: current)
    }

    /// Moves to the nearest earlier available place, dropping the unavailable ones stepped over; `nil` (and no move)
    /// when there is none — the unavailable ones are dropped all the same.
    mutating func back(isAvailable: (NavigationPlace) -> Bool) -> NavigationPlace? {
        var candidate = index - 1
        while candidate >= 0, !isTarget(entries[candidate], isAvailable) {
            entries.remove(at: candidate)
            index -= 1
            candidate -= 1
        }
        guard candidate >= 0 else { return nil }
        index = candidate
        return entries[index]
    }

    /// Moves to the nearest later available place, dropping the unavailable ones stepped over.
    mutating func forward(isAvailable: (NavigationPlace) -> Bool) -> NavigationPlace? {
        let candidate = index + 1
        while candidate < entries.count, !isTarget(entries[candidate], isAvailable) {
            entries.remove(at: candidate)
        }
        guard candidate < entries.count else { return nil }
        index = candidate
        return entries[index]
    }

    /// Drops every entry but the shown one that `isGone` matches (a deleted Flow, a device that left the Home), then
    /// merges neighbours that became the same place.
    mutating func removeAll(where isGone: (NavigationPlace) -> Bool) {
        var kept: [NavigationPlace] = []
        var keptIndex = 0
        for (position, place) in entries.enumerated() {
            let isCurrent = position == index
            guard isCurrent || !isGone(place) else { continue }
            if let last = kept.last, last.isSameLocation(as: place) {
                // Two entries for one place, now neighbours: keep one, the shown one's payload when it is involved.
                if isCurrent {
                    kept[kept.count - 1] = place
                    keptIndex = kept.count - 1
                }
                continue
            }
            kept.append(place)
            if isCurrent {
                keptIndex = kept.count - 1
            }
        }
        entries = kept
        index = keptIndex
    }
}
