// ImportDeviceRow — one `device_refs` entry of an import and the user's devices ranked for it (PRD §10 "Living
// Room Lamp → pick one of your lights"; ADR 0029 §1).

import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// A symbolic device ref and the candidates the sheet offers for it.
public struct ImportDeviceRow: Sendable, Hashable, Identifiable {
    /// A titled group of the device popup.
    public struct MenuSection: Sendable, Hashable, Identifiable {
        public var title: String
        public var devices: [Device]

        public var id: String {
            title
        }
    }

    public static let suggestedTitle = "Suggested"

    public let ref: Slug
    public let hint: String
    public let type: String
    public let capabilities: [String]
    /// Every device, best first: same type with every capability, then same type, then the rest; each group by
    /// room ("No room" last), then name.
    public let candidates: [Device]
    /// How many leading `candidates` match the type and have every capability.
    public let exactMatchCount: Int
    /// How many leading `candidates` match the type (exact matches included).
    public let typeMatchCount: Int
    /// The chosen device; `nil` leaves the ref unmapped (its `$device.<ref>` stays and the canvas flags it).
    public var selection: DeviceID?

    public init(ref: Slug, device: FlowDocument.DeviceRef, devices: [Device]) {
        self.ref = ref
        hint = device.hint
        type = device.type
        capabilities = device.capabilities
        let needed = Set(device.capabilities)
        let sameType = devices.filter { $0.type.rawValue == device.type }
        let exact = sameType.filter { needed.isSubset(of: $0.capabilities.map(\.stringValue)) }
        let typeOnly = sameType.filter { candidate in !exact.contains { $0.id == candidate.id } }
        let rest = devices.filter { $0.type.rawValue != device.type }
        candidates = Self.byRoomThenName(exact) + Self.byRoomThenName(typeOnly) + Self.byRoomThenName(rest)
        exactMatchCount = exact.count
        typeMatchCount = sameType.count
        selection = exact.count == 1 ? exact[0].id : nil
    }

    /// Duplicate to home (D-159): the same ranking, but a device is pre-picked only when exactly one candidate has
    /// `source`'s type, room name and device name (case-insensitive); otherwise nothing is.
    public init(ref: Slug, device: FlowDocument.DeviceRef, devices: [Device], source: Device?) {
        self.init(ref: ref, device: device, devices: devices)
        selection = source.flatMap { source in
            let same = devices.filter { candidate in
                candidate.type == source.type
                    && Self.sameText(candidate.room, source.room) && Self.sameText(candidate.name, source.name)
            }
            return same.count == 1 ? same[0].id : nil
        }
    }

    private static func sameText(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): true
        case let (left?, right?): left.caseInsensitiveCompare(right) == .orderedSame
        default: false
        }
    }

    public var id: Slug {
        ref
    }

    /// The chosen device, when it is among the candidates.
    public var selectedDevice: Device? {
        candidates.first { $0.id == selection }
    }

    /// The popup's groups: "Suggested" (the type matches, best first), then every other device grouped by room.
    public var menuSections: [MenuSection] {
        var sections: [MenuSection] = []
        if typeMatchCount > 0 {
            sections.append(MenuSection(title: Self.suggestedTitle, devices: Array(candidates.prefix(typeMatchCount))))
        }
        for group in DeviceListing.groups(devices: Array(candidates.dropFirst(typeMatchCount))) {
            sections.append(MenuSection(title: group.title, devices: group.devices))
        }
        return sections
    }

    /// Room (alphabetical, "No room" last), then name.
    static func byRoomThenName(_ devices: [Device]) -> [Device] {
        devices.sorted { lhs, rhs in
            switch (lhs.room, rhs.room) {
            case let (left?, right?) where left != right:
                left.localizedStandardCompare(right) == .orderedAscending
            case (nil, _?):
                false
            case (_?, nil):
                true
            default:
                lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }
}
