// DeviceFieldDisplay — what the closed Device field shows, as a pure value (D-87, D-94): one line with the type
// glyph, the name and the room in secondary text (the type added when two devices in one room share the name), and
// the one state line under it, only when there is something to say: unreachable, no longer in this Home, needs a
// device. While HomeKit is still connecting the field reads "Loading devices…". Never an identifier. UIKit-free and
// SwiftUI-free so `swift test` covers every state.

import DeviceKit
import Foundation

/// The words of the Device field and the device picker, in one place (D-87, D-88, D-94).
public enum DeviceFieldText {
    public static let placeholder = "Choose a device…"
    public static let loading = "Loading devices…"
    public static let chooseDevice = "Choose a device"
    public static let noLongerInHome = "No longer in this Home"
    public static let unnamedGone = "A device no longer in this Home"
    public static let leftHome = "left this Home"
    public static let goneLine =
        "This device is no longer in this Home. Choose another one, or add it back in the Home app."
    public static let nothingToSet = "Nothing to set"
    public static let suggested = "Suggested"
    public static let otherAccessories = "Other accessories"
    public static let otherAccessoriesHelp = "nothing standard to show"
    public static let anyDetail = "every device that reports it"
    public static let anyRowDetail = "every device that reports the capability"
    public static let unreachable = "Unreachable"

    /// The import sentence (D-94): the field's state line and the form's banner.
    public static func importLine(ref: String) -> String {
        "This Flow was imported. Its author called this device \u{201C}\(ref)\u{201D}; choose one of yours to "
            + "stand in for it."
    }

    /// "Unreachable · last seen 2 d ago", or "Unreachable" when the device was never seen.
    public static func unreachableLine(_ device: Device, now: Date) -> String {
        guard let seen = device.lastSeen else { return unreachable }
        return "\(unreachable) · last seen \(DeviceValueFormatter.relative(seen, now: now))"
    }

    /// The multi-device line when some of the chosen devices have left the Home.
    public static func goneCountLine(_ count: Int) -> String {
        count == 1
            ? "One of these devices is no longer in this Home. Remove it or choose another one."
            : "\(count) of these devices are no longer in this Home. Remove them or choose others."
    }
}

/// The closed Device field and its state line.
public struct DeviceFieldDisplay: Sendable, Hashable {
    public enum Tone: Sendable, Hashable {
        /// A chosen device: name in primary text.
        case normal
        /// Nothing chosen yet, or the Home is still loading: tertiary text.
        case placeholder
        /// Something the owner has to fix (needs a device, no longer in this Home): `warning`.
        case warning
        /// An unreachable device: stated in `danger`, not shouted (the field keeps its text).
        case danger
    }

    /// The line under the field; present only when there is something to say.
    public struct StateLine: Sendable, Hashable {
        public var text: String
        public var tone: Tone
    }

    /// One chip of a several-device selection.
    public struct Chip: Sendable, Hashable, Identifiable {
        /// The stored entry (a device id, `"$device.<ref>"`), which the chip removes.
        public var id: String
        public var text: String
        public var glyph: String?
        public var isWarning: Bool
        /// The full name for the tooltip and VoiceOver.
        public var help: String
    }

    /// SF Symbol before the name: the device type, "Any device", or the warning glyph.
    public var glyph: String?
    public var title: String
    /// The secondary text after the name: the room (and type on a clash), the rooms of several devices.
    public var detail: String?
    public var tone: Tone
    public var line: StateLine?
    public var chips: [Chip] = []

    /// What VoiceOver reads for the field's value: the whole text, never the truncated one.
    public var accessibilityValue: String {
        ([title, detail].compactMap(\.self) + [line?.text].compactMap(\.self)).joined(separator: ", ")
    }

    /// Whether choosing from the picker is what the field asks for (the open-import chip and the field).
    public var needsChoice: Bool {
        tone == .warning
    }

    public static let warningGlyph = "exclamationmark.triangle"
    public static let anyGlyph = "asterisk.circle"

    /// The field for `selection` (the stored ids) against the Home's `devices`. An empty `devices` means the
    /// list has not arrived (HomeKit connects ~8 s after launch, the 7c.7 rule). `lastKnownName` names a device
    /// that has left the Home when anything remembers it (D-94).
    public static func make(
        selection: [String],
        devices: [Device],
        allowsAny: Bool = false,
        now: Date = Date(),
        lastKnownName: (String) -> String? = { _ in nil }
    ) -> DeviceFieldDisplay {
        let byID = Dictionary(devices.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        let isLoaded = !devices.isEmpty
        switch selection.count {
        case 0:
            return DeviceFieldDisplay(title: DeviceFieldText.placeholder, tone: .placeholder)
        case 1:
            return single(
                selection[0], devices: devices, allowsAny: allowsAny, now: now, lastKnownName: lastKnownName
            )
        default:
            return several(selection, byID: byID, isLoaded: isLoaded, lastKnownName: lastKnownName)
        }
    }

    // MARK: - One device

    private static func single(
        _ id: String,
        devices: [Device],
        allowsAny: Bool,
        now: Date,
        lastKnownName: (String) -> String?
    ) -> DeviceFieldDisplay {
        if let ref = UnmappedRef.ref(in: id) {
            return DeviceFieldDisplay(
                glyph: warningGlyph, title: DeviceFieldText.chooseDevice, tone: .warning,
                line: StateLine(text: DeviceFieldText.importLine(ref: ref), tone: .warning)
            )
        }
        if allowsAny, id == AnyDeviceChoice.value {
            return DeviceFieldDisplay(
                glyph: anyGlyph, title: AnyDeviceChoice.title, detail: DeviceFieldText.anyDetail, tone: .normal
            )
        }
        if let device = devices.first(where: { $0.id.rawValue == id }) {
            let clash = DeviceListing
                .sameNameInRoom(devices.filter { $0.name.lowercased() == device.name.lowercased() })
                .contains(id)
            return DeviceFieldDisplay(
                glyph: DeviceLabels.symbol(for: device.type), title: device.name,
                detail: detail(of: device, withType: clash),
                tone: device.reachable ? .normal : .danger,
                line: device.reachable
                    ? nil : StateLine(text: DeviceFieldText.unreachableLine(device, now: now), tone: .danger)
            )
        }
        guard !devices.isEmpty else {
            return DeviceFieldDisplay(title: DeviceFieldText.loading, tone: .placeholder)
        }
        let name = lastKnownName(id)
        return DeviceFieldDisplay(
            glyph: warningGlyph, title: name ?? DeviceFieldText.unnamedGone,
            detail: name == nil ? nil : DeviceFieldText.leftHome, tone: .warning,
            line: StateLine(text: DeviceFieldText.goneLine, tone: .warning)
        )
    }

    /// "Kitchen", "Kitchen · Lock" on a same-name clash, the type alone for a device with no room.
    static func detail(of device: Device, withType: Bool) -> String? {
        let parts = [
            device.room?.isEmpty == false ? device.room : nil,
            withType ? DeviceLabels.typeName(device.type) : nil,
        ]
        let text = parts.compactMap(\.self).joined(separator: " \u{00B7} ")
        return text.isEmpty ? nil : text
    }

    // MARK: - Several devices

    private static func several(
        _ selection: [String],
        byID: [String: Device],
        isLoaded: Bool,
        lastKnownName: (String) -> String?
    ) -> DeviceFieldDisplay {
        let title = "\(selection.count) devices"
        guard isLoaded else {
            return DeviceFieldDisplay(title: title, tone: .placeholder)
        }
        let found = selection.compactMap { byID[$0] }
        var rooms: [String] = []
        for room in found.compactMap(\.room) where !room.isEmpty && !rooms.contains(room) {
            rooms.append(room)
        }
        let chips = selection.map { chip(for: $0, byID: byID, lastKnownName: lastKnownName) }
        let ref = selection.lazy.compactMap { UnmappedRef.ref(in: $0) }.first
        let gone = selection.count { UnmappedRef.ref(in: $0) == nil && byID[$0] == nil }
        let unreachable = found.filter { !$0.reachable }
        let line: StateLine? = if let ref {
            StateLine(text: DeviceFieldText.importLine(ref: ref), tone: .warning)
        } else if gone > 0 {
            StateLine(text: DeviceFieldText.goneCountLine(gone), tone: .warning)
        } else if !unreachable.isEmpty {
            StateLine(
                text: "\(DeviceFieldText.unreachable): " + unreachable.map(\.name).joined(separator: ", "),
                tone: .danger
            )
        } else {
            nil
        }
        return DeviceFieldDisplay(
            title: title, detail: rooms.isEmpty ? nil : rooms.joined(separator: ", "),
            tone: ref != nil || gone > 0 ? .warning : .normal, line: line, chips: chips
        )
    }

    private static func chip(
        for id: String, byID: [String: Device], lastKnownName: (String) -> String?
    ) -> Chip {
        if let ref = UnmappedRef.ref(in: id) {
            let text = "\(DeviceFieldText.chooseDevice) \u{00B7} \(ref)"
            return Chip(
                id: id, text: MiddleElision.chip(text), glyph: warningGlyph, isWarning: true,
                help: DeviceFieldText.importLine(ref: ref)
            )
        }
        if let device = byID[id] {
            let help = [device.name, device.room].compactMap(\.self).joined(separator: ", ")
            return Chip(
                id: id, text: MiddleElision.chip(device.name), glyph: DeviceLabels.symbol(for: device.type),
                isWarning: false, help: help
            )
        }
        let name = lastKnownName(id)
        return Chip(
            id: id, text: MiddleElision.chip(name ?? DeviceFieldText.noLongerInHome), glyph: warningGlyph,
            isWarning: true, help: (name.map { "\($0): " } ?? "") + DeviceFieldText.noLongerInHome
        )
    }
}
