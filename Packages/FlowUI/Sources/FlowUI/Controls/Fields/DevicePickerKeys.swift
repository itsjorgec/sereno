// DevicePickerKeys — the device picker's keyboard, as pure functions (D-88, mockup 06 "Keyboard"): the search field
// has focus; ↑ ↓ move through the choosable rows and the "Other accessories" header, and skip room headings and
// dimmed rows; ↩ chooses and closes (on the header it opens or closes the group); with several devices allowed,
// Space ticks the highlighted row without closing when the search is empty or the row was reached with the arrow
// keys since the last typed character (otherwise it types a space: names have spaces), and ↩ finishes (ticking the
// highlighted row first when it is not ticked); → opens and ← closes "Other accessories" from its header, ← on a row
// inside it reached with the arrow keys goes to the header, and elsewhere ← → move the caret; one ⎋ closes. While a
// search holds "Other accessories" open its header is no stop at all (it cannot be closed then): ↑ ↓ skip it, the
// search's first target is its first matching row, and ↩ chooses that row. UIKit-free so `swift test` covers it.

import Foundation

enum DevicePickerKeys {
    /// The highlight id of the "Any device" row.
    static let anyID = "any"
    /// The highlight id of the "Other accessories" header.
    static let otherHeaderID = "header:other"

    /// What can take the highlight, in order: "Any device", then each section's choosable rows while it is open;
    /// "Other accessories" contributes its header first (→ and ↩ open it from there), except while a search
    /// (`searching`) holds the group open: the header cannot be toggled then, so it is no stop.
    static func targets(_ listing: DevicePickerListing, searching: Bool = false) -> [String] {
        var result = listing.showsAny ? [anyID] : []
        for section in listing.sections {
            if section.kind == .otherAccessories, !searching {
                result.append(otherHeaderID)
            }
            if section.isOpen {
                result += section.rows.filter(\.isChoosable).map(\.id)
            }
        }
        return result
    }

    /// The stored value a highlight id chooses.
    static func value(of target: String, in listing: DevicePickerListing) -> String? {
        if target == anyID {
            return listing.showsAny ? AnyDeviceChoice.value : nil
        }
        return listing.visibleRows.first { $0.id == target && $0.isChoosable }?.device.id.rawValue
    }

    /// Where the highlight starts: the first chosen row, else the first target.
    static func initial(_ listing: DevicePickerListing, selection: [String], searching: Bool = false) -> String? {
        let targets = targets(listing, searching: searching)
        if AnyDeviceChoice.isAny(selection), targets.contains(anyID) {
            return anyID
        }
        return targets.first { value(of: $0, in: listing).map(selection.contains) == true } ?? targets.first
    }

    /// The highlight after ↑ (`delta` -1) or ↓ (+1), clamped to the ends; from nothing, ↓ takes the first and ↑ the
    /// last. A highlight the listing no longer has starts over.
    static func move(
        _ current: String?, by delta: Int, in listing: DevicePickerListing, searching: Bool = false
    ) -> String? {
        let targets = targets(listing, searching: searching)
        guard !targets.isEmpty else { return nil }
        guard let current, let index = targets.firstIndex(of: current) else {
            return delta < 0 ? targets.last : targets.first
        }
        return targets[max(0, min(targets.count - 1, index + delta))]
    }

    /// The highlight kept across a new listing (a search, a live update): the same row if it is still there,
    /// else the first target.
    static func keep(_ current: String?, in listing: DevicePickerListing, searching: Bool = false) -> String? {
        let targets = targets(listing, searching: searching)
        if let current, targets.contains(current) {
            return current
        }
        return targets.first
    }

    /// ↩: the selection after choosing the highlighted row, and whether the picker closes. Single choice
    /// chooses and closes; with several allowed, ↩ finishes, ticking the highlighted row first if it is not.
    static func submit(
        _ current: String?, in listing: DevicePickerListing, selection: [String], allowsMultiple: Bool
    ) -> (selection: [String], dismiss: Bool) {
        if current == otherHeaderID {
            // The header opens or closes its group (the caller toggles it); the picker stays open.
            return (selection, false)
        }
        guard let current, let value = value(of: current, in: listing) else { return (selection, true) }
        if selection.contains(value) {
            // Already chosen: ↩ only closes (it never unticks).
            return (selection, true)
        }
        let chosen = UnmappedRef.choosing(value, in: selection, allowsMultiple: allowsMultiple).selection
        return (chosen, true)
    }

    /// Space: ticks or unticks the highlighted row without closing (several allowed only).
    static func tick(
        _ current: String?, in listing: DevicePickerListing, selection: [String]
    ) -> [String] {
        guard let current, let value = value(of: current, in: listing) else { return selection }
        return UnmappedRef.choosing(value, in: selection, allowsMultiple: true).selection
    }

    /// Whether Space ticks the highlighted row rather than typing a space into the search (D-88): only with
    /// several devices allowed, and only when the search is empty or the highlight was reached with the arrow keys
    /// since the last typed character ("Den" ↓ Space ticks; "Den" Space types "Den ").
    static func spaceTicks(query: String, highlight: String?, arrowed: Bool, allowsMultiple: Bool) -> Bool {
        guard allowsMultiple, highlight != nil else { return false }
        return query.isEmpty || arrowed
    }

    /// What ← (`delta` -1) or → (+1) does in the picker, or `nil` when the search field keeps the key for its caret.
    enum Horizontal: Equatable, Sendable {
        /// → on the closed "Other accessories" header.
        case open
        /// ← on the open header (not while a search holds the group open).
        case close
        /// ← on a row inside the open group, reached with the arrow keys, while no search holds the group open.
        case toHeader
    }

    /// `arrowed`: the highlight was reached with the arrow keys since the last typed character (the Space rule's
    /// condition). A row the pointer rests on never takes ← from the caret; nor does any row while a search holds
    /// the group open, since there is no header stop to go to then.
    static func horizontal(
        _ delta: Int, current: String?, in listing: DevicePickerListing, searching: Bool, arrowed: Bool
    ) -> Horizontal? {
        guard let current, let other = listing.sections.first(where: { $0.kind == .otherAccessories }) else {
            return nil
        }
        if current == otherHeaderID {
            if delta > 0, !other.isOpen {
                return .open
            }
            if delta < 0, other.isOpen, !searching {
                return .close
            }
            return nil
        }
        if delta < 0, arrowed, !searching, other.isOpen, other.rows.contains(where: { $0.id == current }) {
            return .toHeader
        }
        return nil
    }
}
