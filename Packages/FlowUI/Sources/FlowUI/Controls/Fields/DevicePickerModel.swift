// DevicePickerModel — what the device picker shows, kept so that scrolling and live readings stay cheap
// (2026-11-05, "the scroll in the device picker skips"):
// - The listing (grouping, sorting, same-name check, search) is computed once per change of the Home's structure
//   (ids, names, rooms, types, capabilities and their names), the search, the Suggested capability, "Other
//   accessories" open or closed, or the Home having answered; never per redraw and never for a highlight.
// - Live readings do not touch the listing: each device has one `DevicePickerLiveDevice` that its rows read, and a
//   feed update writes only the devices whose values changed, so only their rows redraw.
// - The highlight is a `PickerHighlight`: per-row flags, scrolling only for keyboard moves.
// UIKit-free so `swift test` covers it.

import DeviceKit
import Foundation
import Observation

/// The live copy of one device a picker row shows.
@MainActor
@Observable
final class DevicePickerLiveDevice {
    fileprivate(set) var device: Device

    init(_ device: Device) {
        self.device = device
    }
}

/// What the picker's listing depends on in a device: everything but its live values (state, reachability,
/// last seen), which only the rows show.
struct DevicePickerStructure: Equatable, Sendable {
    private struct Entry: Equatable, Sendable {
        var id: DeviceID
        var name: String
        var room: String?
        var type: DeviceType
        var capabilities: [Capability]
        var capabilityNames: [String: String]
    }

    private let entries: [Entry]

    init(_ devices: [Device]) {
        entries = devices.map {
            Entry(
                id: $0.id, name: $0.name, room: $0.room, type: $0.type, capabilities: $0.capabilities,
                capabilityNames: $0.capabilityNames
            )
        }
    }
}

@MainActor
@Observable
final class DevicePickerModel {
    let mode: DevicePickerMode
    let allowsAny: Bool
    let highlight = PickerHighlight()

    private(set) var query = ""
    private(set) var otherExpanded = false
    /// The Suggested group's capability, for an import's open device only (D-94).
    private(set) var suggestion: Capability?
    private(set) var homeLoaded: Bool
    /// Bumped when the Home's structure changes; the listing's only dependency on the devices.
    private var structureVersion = 0

    @ObservationIgnored private var structure: DevicePickerStructure
    /// The Home as it was at the last structural change: what the listing is computed from.
    @ObservationIgnored private var structureDevices: [Device]
    @ObservationIgnored private var live: [String: Device]
    @ObservationIgnored private var boxes: [String: DevicePickerLiveDevice] = [:]
    @ObservationIgnored private var cache: (key: ListingKey, listing: DevicePickerListing)?

    /// Where the pointer was last reported over a row, and whether the listing changed since it last moved
    /// (``hover(_:at:)``).
    @ObservationIgnored private var lastPointer: CGPoint?
    @ObservationIgnored private var pointerHeld = false

    /// How many times the listing was computed (tests: never for a highlight or a reading).
    @ObservationIgnored private(set) var listingComputations = 0
    /// How many live devices a home update rewrote (tests: one changed device, one write).
    @ObservationIgnored private(set) var liveWrites = 0

    private struct ListingKey: Equatable {
        var structure: Int
        var query: String
        var otherExpanded: Bool
        var suggestion: Capability?
        var homeLoaded: Bool
    }

    init(
        devices: [Device], mode: DevicePickerMode, allowsAny: Bool, suggestion: Capability?, homeLoaded: Bool
    ) {
        self.mode = mode
        self.allowsAny = allowsAny
        self.suggestion = suggestion
        self.homeLoaded = homeLoaded
        structure = DevicePickerStructure(devices)
        structureDevices = devices
        live = Self.byID(devices)
    }

    // MARK: - Listing

    /// The picker's content, computed on first read after one of its inputs changed.
    var listing: DevicePickerListing {
        let key = ListingKey(
            structure: structureVersion, query: query, otherExpanded: otherExpanded, suggestion: suggestion,
            homeLoaded: homeLoaded
        )
        if let cache, cache.key == key {
            return cache.listing
        }
        listingComputations += 1
        let listing = DeviceListing.picker(
            devices: structureDevices, query: query, mode: mode, allowsAny: allowsAny, suggest: suggestion,
            otherExpanded: otherExpanded, homeLoaded: homeLoaded
        )
        cache = (key, listing)
        return listing
    }

    /// The live copy of the device a row shows; made on first use from the latest Home.
    func liveDevice(for row: DevicePickerRow) -> DevicePickerLiveDevice {
        let id = row.device.id.rawValue
        if let box = boxes[id] {
            return box
        }
        let box = DevicePickerLiveDevice(live[id] ?? row.device)
        boxes[id] = box
        return box
    }

    // MARK: - Inputs

    /// A new copy of the Home (the feed's live list, or the form's). A structural change recomputes the listing;
    /// a change of values only rewrites the live devices that differ.
    func update(devices: [Device]) {
        live = Self.byID(devices)
        let next = DevicePickerStructure(devices)
        if next != structure {
            structure = next
            structureDevices = devices
            structureVersion += 1
            keepHighlight()
        }
        for (id, box) in boxes {
            if let device = live[id], device != box.device {
                box.device = device
                liveWrites += 1
            }
        }
    }

    func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        highlight.typed()
        keepHighlight()
    }

    func setSuggestion(_ capability: Capability?) {
        guard capability != suggestion else { return }
        suggestion = capability
        keepHighlight()
    }

    func setHomeLoaded(_ loaded: Bool) {
        guard loaded != homeLoaded else { return }
        homeLoaded = loaded
        keepHighlight()
    }

    /// Opens or closes "Other accessories". Closing it with the highlight inside moves the highlight to its header
    /// (not while a search holds the group open: then it stays open and the header is no stop).
    func setOtherExpanded(_ open: Bool) {
        guard open != otherExpanded else { return }
        let inside = highlight.current.map { $0.hasPrefix(Self.otherSectionPrefix) } ?? false
        otherExpanded = open
        if !open, inside, !searching {
            highlight.set(DevicePickerKeys.otherHeaderID, from: .keyboard)
        } else {
            keepHighlight()
        }
    }

    // MARK: - Highlight and keys

    /// On open: the chosen row, else the first.
    func start(selection: [String]) {
        highlight.set(DevicePickerKeys.initial(listing, selection: selection, searching: searching), from: .list)
    }

    /// The pointer is over a row (only choosable rows and the header take it; the header not while a search holds
    /// its group open, when it is no stop). `location` is the pointer in global coordinates: after the listing
    /// changed (a typed character, a structural update, the group opening), rows slide under a pointer that has not
    /// moved and report it; those reports are ignored until the pointer is reported somewhere else, so ↩ after
    /// typing takes the first match, not the row that slid under a resting pointer. A pointer first seen after the
    /// change also waits for a move. `nil` (tests, accessibility) takes the highlight as before.
    func hover(_ id: String, at location: CGPoint? = nil) {
        if let location {
            let moved = lastPointer.map { $0 != location } ?? false
            lastPointer = location
            if pointerHeld, !moved {
                return
            }
            pointerHeld = false
        }
        guard DevicePickerKeys.targets(listing, searching: searching).contains(id) else { return }
        highlight.set(id, from: .pointer)
    }

    /// ↑ ↓.
    func move(by delta: Int) {
        highlight.set(
            DevicePickerKeys.move(highlight.current, by: delta, in: listing, searching: searching), from: .keyboard
        )
    }

    /// A search is typed (the listing's own test: surrounding spaces do not count). While it is, "Other
    /// accessories" is held open whenever it is listed, and its header is no stop.
    var searching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether Space ticks rather than types (D-88).
    func spaceTicks(allowsMultiple: Bool) -> Bool {
        DevicePickerKeys.spaceTicks(
            query: query, highlight: highlight.current, arrowed: highlight.source == .keyboard,
            allowsMultiple: allowsMultiple
        )
    }

    /// What ← / → would do now; `nil` leaves the key to the search field's caret.
    func horizontal(_ delta: Int) -> DevicePickerKeys.Horizontal? {
        DevicePickerKeys.horizontal(
            delta, current: highlight.current, in: listing, searching: searching,
            arrowed: highlight.source == .keyboard
        )
    }

    /// ← / →; returns whether the picker took the key.
    @discardableResult
    func performHorizontal(_ delta: Int) -> Bool {
        switch horizontal(delta) {
        case .open: setOtherExpanded(true)
        case .close: setOtherExpanded(false)
        case .toHeader: highlight.set(DevicePickerKeys.otherHeaderID, from: .keyboard)
        case nil: return false
        }
        return true
    }

    private func keepHighlight() {
        pointerHeld = true
        highlight.set(DevicePickerKeys.keep(highlight.current, in: listing, searching: searching), from: .list)
    }

    /// Row ids of "Other accessories" start with its section id (`DevicePickerRow.id`).
    private static let otherSectionPrefix = "other|"

    private static func byID(_ devices: [Device]) -> [String: Device] {
        Dictionary(devices.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
    }
}
