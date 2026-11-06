// Pure models behind the picker controls: room grouping and search, capability intersection, flow choices.
// UIKit-free and SwiftUI-free so `swift test` covers them.

import DeviceKit
import Foundation

/// One room section of the device picker.
public struct DeviceGroup: Identifiable, Sendable, Hashable {
    /// The room name, `nil` for devices without a room.
    public var room: String?
    public var devices: [Device]
    public var id: String {
        room ?? DeviceListing.noRoomTitle
    }

    public var title: String {
        id
    }
}

/// Grouping and search for `DevicePickerControl` (DESIGN §8 "searchable picker grouped by room").
public enum DeviceListing {
    public static let noRoomTitle = "No room"

    /// Devices matching `query` (case-insensitive substring over name, room, type and id), grouped by room.
    /// Rooms sort alphabetically with "No room" last; devices sort by name within a room.
    public static func groups(devices: [Device], query: String = "") -> [DeviceGroup] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = needle.isEmpty ? devices : devices.filter { matches($0, needle) }
        let byRoom = Dictionary(grouping: matching, by: \.room)
        return byRoom
            .map { room, members in
                DeviceGroup(
                    room: room,
                    devices: members.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                )
            }
            .sorted { lhs, rhs in
                switch (lhs.room, rhs.room) {
                case (nil, nil): false
                case (nil, _): false
                case (_, nil): true
                case let (left?, right?): left.localizedStandardCompare(right) == .orderedAscending
                }
            }
    }

    static func matches(_ device: Device, _ needle: String) -> Bool {
        [device.name, device.room ?? "", device.type.rawValue, device.id.rawValue]
            .contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    /// The summary shown in a collapsed picker: the device name, "N devices", or a placeholder. Never an
    /// identifier: an id the Home does not have reads "Loading devices…" before the list has arrived and
    /// "No longer in this Home" after (D-87, D-94).
    public static func summary(selection: [String], devices: [Device]) -> String {
        switch selection.count {
        case 0: return DeviceFieldText.placeholder
        case 1:
            if let device = devices.first(where: { $0.id.rawValue == selection[0] }) {
                return device.name
            }
            return devices.isEmpty ? DeviceFieldText.loading : DeviceFieldText.noLongerInHome
        default: return "\(selection.count) devices"
        }
    }

    // MARK: - The device picker (D-88)

    /// The ids of devices that share their name with another device in the same room, so the type is added
    /// to tell them apart (D-87). The rule is the canvas's (`CanvasDeviceNames`): names compared ignoring case,
    /// rooms exactly.
    public static func sameNameInRoom(_ devices: [Device]) -> Set<String> {
        var counts: [SameNameKey: Int] = [:]
        for device in devices {
            counts[SameNameKey(device), default: 0] += 1
        }
        return Set(devices.filter { (counts[SameNameKey($0)] ?? 0) > 1 }.map(\.id.rawValue))
    }

    /// Whether a Device Action has nothing to set on `device` (D-88): no writable capability (D-31).
    public static func hasNothingToSet(_ device: Device) -> Bool {
        !device.capabilities.contains(where: \.isWritable)
    }

    /// The device picker's content for `devices` (the whole Home) and the search `query` (D-88): "Any device"
    /// first where `allowsAny`; a Suggested group for an import's open device (`suggest`, the capability the
    /// step uses; D-94); the rooms as headings, devices by name; "Other accessories (N)" last, closed unless
    /// `otherExpanded` or the search matches inside it (D-84). In `.action` mode a device with nothing to set is
    /// listed with the reason and cannot be chosen.
    public static func picker(
        devices: [Device],
        query: String = "",
        mode: DevicePickerMode = .trigger,
        allowsAny: Bool = false,
        suggest: Capability? = nil,
        otherExpanded: Bool = false
    ) -> DevicePickerListing {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !devices.isEmpty else {
            return DevicePickerListing(showsAny: false, sections: [], empty: .loading, footer: "")
        }
        let clashes = sameNameInRoom(devices)
        let matching = DeviceTableListing.filter(devices, search: needle)
        let split = DeviceTableListing.split(matching)
        func row(_ device: Device, section: String, showsRoom: Bool = false) -> DevicePickerRow {
            DevicePickerRow(
                device: device, section: section, showsType: clashes.contains(device.id.rawValue),
                showsRoom: showsRoom,
                reason: mode == .action && hasNothingToSet(device) ? DeviceFieldText.nothingToSet : nil,
                lead: lead(on: device, query: needle)
            )
        }
        var sections: [DevicePickerSection] = []
        if let suggest {
            let candidates = byName(split.main.filter {
                $0.capabilities.contains(suggest) && (mode == .trigger || !hasNothingToSet($0))
            })
            if !candidates.isEmpty {
                let id = "suggested"
                sections.append(DevicePickerSection(
                    kind: .suggested, id: id, title: DeviceFieldText.suggested,
                    help: suggestionHelp(suggest, mode: mode),
                    rows: candidates.prefix(suggestedLimit).map { row($0, section: id, showsRoom: true) }
                ))
            }
        }
        for group in groups(devices: split.main) {
            let id = "room:" + group.id
            sections.append(DevicePickerSection(
                kind: .room, id: id, title: group.title, rows: group.devices.map { row($0, section: id) }
            ))
        }
        let others = devices.filter(DeviceTableListing.isOtherAccessory)
        if !others.isEmpty, needle.isEmpty || !split.other.isEmpty {
            let id = "other"
            let isOpen = otherExpanded || !needle.isEmpty
            sections.append(DevicePickerSection(
                kind: .otherAccessories, id: id, title: DeviceFieldText.otherAccessories,
                help: DeviceFieldText.otherAccessoriesHelp,
                rows: byName(split.other).map { row($0, section: id) },
                count: needle.isEmpty ? others.count : split.other.count, isOpen: isOpen
            ))
        }
        let showsAny = allowsAny && AnyDeviceChoice.isOffered(query: needle)
        let hasRows = sections.contains { !$0.rows.isEmpty }
        let footer = needle.isEmpty
            ? countText(devices.count)
            : "\(matching.count) of \(countText(devices.count))"
        return DevicePickerListing(
            showsAny: showsAny, sections: sections,
            empty: hasRows || showsAny ? nil : .noMatch(needle), footer: footer
        )
    }

    /// How many suggestions the Suggested group lists at most.
    public static let suggestedLimit = 5

    /// "1 device", "67 devices".
    public static func countText(_ count: Int) -> String {
        count == 1 ? "1 device" : "\(count) devices"
    }

    /// The capability the search names on `device`, which then leads its readings ("battery" puts Battery
    /// first, mockup 06 "Search by capability"); `nil` when the search matches the device itself.
    static func lead(on device: Device, query: String) -> Capability? {
        guard !query.isEmpty else { return nil }
        let own = [device.name, device.room ?? "", DeviceLabels.typeName(device.type)]
        guard !own.contains(where: { $0.localizedCaseInsensitiveContains(query) }) else { return nil }
        return device.capabilities.first {
            DeviceLabels.name(of: $0, on: device).localizedCaseInsensitiveContains(query)
                || $0.stringValue.localizedCaseInsensitiveContains(query)
        }
    }

    static func suggestionHelp(_ capability: Capability, mode: DevicePickerMode) -> String {
        let name = DeviceLabels.name(of: capability)
        return mode == .action ? "can set \(name)" : "report \(name)"
    }

    private static func byName(_ devices: [Device]) -> [Device] {
        devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private struct SameNameKey: Hashable {
        var name: String
        var room: String?

        init(_ device: Device) {
            name = device.name.lowercased()
            room = device.room
        }
    }
}

/// Which step the device picker serves: a trigger can use every device; an action only those it can set (D-88).
public enum DevicePickerMode: Sendable, Hashable {
    case trigger
    case action
}

/// One device row of the picker (D-88): name line, then the readings line.
public struct DevicePickerRow: Identifiable, Sendable, Hashable {
    public var device: Device
    /// The section the row sits in; a suggested device is listed again in its room.
    public var section: String
    /// The type follows the name when another device in the room has the same name (D-87).
    public var showsType: Bool
    /// The room follows the name (the Suggested group, where rooms are not headings).
    public var showsRoom: Bool
    /// Why the row cannot be chosen ("Nothing to set"); `nil` when it can.
    public var reason: String?
    /// The capability the search named, which leads the readings.
    public var lead: Capability?

    public var id: String {
        section + "|" + device.id.rawValue
    }

    public var isChoosable: Bool {
        reason == nil
    }
}

/// A group of the picker: Suggested, a room, or "Other accessories".
public struct DevicePickerSection: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case suggested
        case room
        case otherAccessories
    }

    public var kind: Kind
    public var id: String
    public var title: String
    public var help: String?
    public var rows: [DevicePickerRow]
    /// "Other accessories (N)": the devices in the group, shown while it is closed.
    public var count: Int = 0
    /// Rooms and Suggested are always open; "Other accessories" opens on a click or a search match.
    public var isOpen = true
}

/// What the picker says when it lists nothing.
public enum DevicePickerEmpty: Sendable, Hashable {
    /// HomeKit has not connected yet (D-94): never "No device matches".
    case loading
    /// The search matched nothing.
    case noMatch(String)

    public var title: String {
        switch self {
        case .loading: DeviceFieldText.loading
        case let .noMatch(query): "No device matches \u{201C}\(query)\u{201D}."
        }
    }

    public var detail: String {
        switch self {
        case .loading: "HomeKit takes a few seconds after Sereno opens."
        case .noMatch: "Devices are added in the Home app and appear here on their own."
        }
    }
}

/// The device picker's content (``DeviceListing/picker(devices:query:mode:allowsAny:suggest:otherExpanded:)``).
public struct DevicePickerListing: Sendable, Hashable {
    public var showsAny: Bool
    public var sections: [DevicePickerSection]
    public var empty: DevicePickerEmpty?
    /// "67 devices", "2 of 67 devices"; empty while loading.
    public var footer: String

    /// The rows the keyboard walks, in order: those of open sections.
    public var visibleRows: [DevicePickerRow] {
        sections.filter(\.isOpen).flatMap(\.rows)
    }
}

/// Which capabilities the capability popup offers (DESIGN §8 "filtered by the chosen device"; D-31).
public enum CapabilityFilter {
    /// The capabilities common to every chosen device, in the first device's order; `Capability.standard` when
    /// nothing is chosen. With `writableOnly`, only writable ones (D-31).
    public static func options(chosen: [Device], writableOnly: Bool = false) -> [Capability] {
        var result: [Capability]
        if let first = chosen.first {
            result = first.capabilities
            for device in chosen.dropFirst() {
                result = result.filter(device.capabilities.contains)
            }
        } else {
            result = Capability.standard
        }
        var seen = Set<Capability>()
        result = result.filter { seen.insert($0).inserted }
        return writableOnly ? result.filter(\.isWritable) : result
    }
}

/// One Flow offered by `FlowPickerControl`.
public struct FlowChoice: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var slug: String

    public init(id: String, name: String, slug: String) {
        self.id = id
        self.name = name
        self.slug = slug
    }
}
