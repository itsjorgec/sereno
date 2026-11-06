// DevicePickerKeys — the device picker's keyboard, as pure functions (D-88, mockup 06 "Keyboard"): the search field
// has focus; ↑ ↓ move through the choosable rows and skip headings and dimmed rows; ↩ chooses and closes; with
// several devices allowed, Space on an empty search ticks the highlighted row without closing and ↩ finishes
// (ticking the highlighted row first when it is not ticked); one ⎋ closes. UIKit-free so `swift test` covers it.

import Foundation

enum DevicePickerKeys {
    /// The highlight id of the "Any device" row.
    static let anyID = "any"

    /// What can take the highlight, in order: "Any device", then every choosable row of an open section.
    static func targets(_ listing: DevicePickerListing) -> [String] {
        (listing.showsAny ? [anyID] : []) + listing.visibleRows.filter(\.isChoosable).map(\.id)
    }

    /// The stored value a highlight id chooses.
    static func value(of target: String, in listing: DevicePickerListing) -> String? {
        if target == anyID {
            return listing.showsAny ? AnyDeviceChoice.value : nil
        }
        return listing.visibleRows.first { $0.id == target && $0.isChoosable }?.device.id.rawValue
    }

    /// Where the highlight starts: the first chosen row, else the first target.
    static func initial(_ listing: DevicePickerListing, selection: [String]) -> String? {
        let targets = targets(listing)
        if AnyDeviceChoice.isAny(selection), targets.contains(anyID) {
            return anyID
        }
        return targets.first { value(of: $0, in: listing).map(selection.contains) == true } ?? targets.first
    }

    /// The highlight after ↑ (`delta` -1) or ↓ (+1), clamped to the ends; from nothing, ↓ takes the first and ↑ the
    /// last. A highlight the listing no longer has starts over.
    static func move(_ current: String?, by delta: Int, in listing: DevicePickerListing) -> String? {
        let targets = targets(listing)
        guard !targets.isEmpty else { return nil }
        guard let current, let index = targets.firstIndex(of: current) else {
            return delta < 0 ? targets.last : targets.first
        }
        return targets[max(0, min(targets.count - 1, index + delta))]
    }

    /// The highlight kept across a new listing (a search, a live update): the same row if it is still there,
    /// else the first target.
    static func keep(_ current: String?, in listing: DevicePickerListing) -> String? {
        let targets = targets(listing)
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

    /// Whether a change of the search text is a Space press that ticks: with several allowed, a lone space typed
    /// into an empty search (a search never starts with a space, so nothing is lost).
    static func isTickPress(old: String, new: String, allowsMultiple: Bool) -> Bool {
        allowsMultiple && old.isEmpty && new == " "
    }
}
