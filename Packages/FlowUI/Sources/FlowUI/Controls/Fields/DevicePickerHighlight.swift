// DevicePickerHighlight — the highlighted row of the device and capability pickers, kept out of the list's view
// state so a highlight change redraws only the two rows it touches. Each row reads its own `PickerHotFlag`; the
// list never reads the highlight. Only a keyboard move or the list's own reset asks the list to scroll: a highlight
// that follows the pointer (which is what happens under a still pointer while the wheel scrolls the list) never
// scrolls, so it cannot fight the user's scroll. UIKit-free so `swift test` covers it.

import Foundation
import Observation

/// What moved the highlight.
enum PickerHighlightSource: Sendable, Equatable {
    /// ↑ ↓ (or ← onto the "Other accessories" header).
    case keyboard
    /// The pointer entered a row.
    case pointer
    /// The picker placed it: on open, or kept across a new listing.
    case list
}

/// One request to bring a row into view; `serial` makes two requests for the same row distinct.
struct PickerScrollRequest: Equatable, Sendable {
    let id: String
    let serial: Int
}

/// Whether one row is highlighted; the row's own view reads it, so only that row redraws when it flips.
@MainActor
@Observable
final class PickerHotFlag {
    fileprivate(set) var isHot: Bool

    init(isHot: Bool) {
        self.isHot = isHot
    }
}

@MainActor
@Observable
final class PickerHighlight {
    /// The highlighted id. Not observed: actions read it, views read their flag (or `shown`).
    @ObservationIgnored private(set) var current: String?
    /// What put it there; typing resets a keyboard highlight to `.list` (`typed()`).
    @ObservationIgnored private(set) var source: PickerHighlightSource = .list
    @ObservationIgnored private var flags: [String: PickerHotFlag] = [:]
    @ObservationIgnored private var serial = 0
    /// How many hot flags were written (tests: a highlight change writes at most two).
    @ObservationIgnored private(set) var flagWrites = 0

    /// The latest request to bring the highlight into view: only for keyboard and list moves.
    private(set) var scrollRequest: PickerScrollRequest?
    /// The highlighted id, observed: for a footer that describes it (the capability list). Rows never read it.
    private(set) var shown: String?

    init(_ initial: String? = nil) {
        current = initial
        shown = initial
    }

    /// The flag a row reads; made on first use, hot when the row is the highlight.
    func flag(_ id: String) -> PickerHotFlag {
        if let flag = flags[id] {
            return flag
        }
        let flag = PickerHotFlag(isHot: id == current)
        flags[id] = flag
        return flag
    }

    /// Moves the highlight. The list scrolls to it only when the keyboard or the list moved it.
    func set(_ id: String?, from source: PickerHighlightSource) {
        guard id != current else {
            // The same row: only an arrow key changes how it was reached (a kept or hovered row stays as it was).
            if source == .keyboard {
                self.source = source
            }
            return
        }
        self.source = source
        if let old = current, let flag = flags[old], flag.isHot {
            flag.isHot = false
            flagWrites += 1
        }
        current = id
        shown = id
        if let id, let flag = flags[id], !flag.isHot {
            flag.isHot = true
            flagWrites += 1
        }
        if let id, Self.scrolls(from: source) {
            serial += 1
            scrollRequest = PickerScrollRequest(id: id, serial: serial)
        }
    }

    /// A character was typed into the search: the highlight no longer counts as reached with the arrow keys.
    func typed() {
        if source == .keyboard {
            source = .list
        }
    }

    /// Whether a highlight moved by `source` brings its row into view. The pointer never scrolls the list.
    nonisolated static func scrolls(from source: PickerHighlightSource) -> Bool {
        source != .pointer
    }
}
