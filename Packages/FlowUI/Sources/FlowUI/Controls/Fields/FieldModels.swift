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

    /// Whether the inspector's device list is stale: the hub now holds a different number of devices than were
    /// loaded (HomeKit finished connecting after the Flow opened, or a device was added or removed). 7c.7.
    public static func needsReload(loaded: Int, available: Int) -> Bool {
        loaded != available
    }

    /// The summary shown in a collapsed picker: the device name, "N devices", or a placeholder.
    public static func summary(selection: [String], devices: [Device]) -> String {
        switch selection.count {
        case 0: "Choose a device…"
        case 1: devices.first { $0.id.rawValue == selection[0] }?.name ?? selection[0]
        default: "\(selection.count) devices"
        }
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
