// Pure (UIKit-free) helpers behind the device and capability pickers: the `$device.<ref>` unmapped state
// (D-46) and the closed Capability field (D-89).

import DeviceKit
import FlowEngine
import FlowFormat

/// An imported Flow whose device was left open keeps the symbolic id `$device.<ref>` in its config (D-46). It reads
/// "Choose a device" with the name the Flow's author used (D-94); the word "Unmapped" is no longer shown.
public enum UnmappedRef {
    public static let summary = DeviceFieldText.chooseDevice
    /// The line for selected ids the loaded Home does not have (D-94).
    public static let notInHome = DeviceFieldText.goneLine

    /// The text after `$device.`, or `nil` when `id` is not a symbolic reference.
    public static func ref(in id: String) -> String? {
        guard id.hasPrefix(DeviceReference.prefix) else { return nil }
        return String(id.dropFirst(DeviceReference.prefix.count))
    }

    /// The chip of an open import entry in a several-device selection: "Choose a device · porch_lamp".
    public static func chipTitle(_ ref: String) -> String {
        "\(DeviceFieldText.chooseDevice) \u{00B7} \(ref)"
    }

    /// The index of the first unmapped entry in `selection`.
    public static func firstIndex(in selection: [String]) -> Int? {
        selection.firstIndex { ref(in: $0) != nil }
    }

    /// The collapsed picker's summary line; an unmapped single selection reads "Choose a device".
    public static func summaryText(selection: [String], devices: [Device]) -> String {
        if selection.count == 1, ref(in: selection[0]) != nil {
            return summary
        }
        return DeviceListing.summary(selection: selection, devices: devices)
    }

    /// The selected device ids the loaded Home does not have. An empty `known` means the device list has not
    /// loaded yet (HomeKit connects ~8 s after launch), so nothing is reported missing until it has (7c.7).
    public static func missing(selection: [String], known: Set<String>) -> [String] {
        guard !known.isEmpty else { return [] }
        return selection.filter { ref(in: $0) == nil && !known.contains($0) }
    }

    /// The warnings for `selection` (D-94): the import sentence with the first open entry's name, then the
    /// "no longer in this Home" sentence for ids the loaded Home does not have.
    public static func messages(selection: [String], known: Set<String>) -> [String] {
        var result: [String] = []
        if let index = firstIndex(in: selection), let open = ref(in: selection[index]) {
            result.append(DeviceFieldText.importLine(ref: open))
        }
        if !missing(selection: selection, known: known).isEmpty {
            result.append(notInHome)
        }
        return result
    }

    /// A selected entry's chip text: "Choose a device · <ref>", the device's name, else "No longer in this Home"
    /// ("Loading devices…" before the list has arrived), elided in the middle so it never widens the inspector
    /// (D-54). Never the raw id (D-87).
    public static func chipText(for id: String, devices: [Device]) -> String {
        if let open = ref(in: id) {
            return MiddleElision.chip(chipTitle(open))
        }
        if let device = devices.first(where: { $0.id.rawValue == id }) {
            return MiddleElision.chip(device.name)
        }
        return devices.isEmpty ? DeviceFieldText.loading : DeviceFieldText.noLongerInHome
    }

    /// The selection after the user picks `id`: the first unmapped entry is replaced, otherwise a normal toggle
    /// (single-select replaces everything). `dismiss` is true when the picker should close.
    public static func choosing(
        _ id: String, in selection: [String], allowsMultiple: Bool
    ) -> (selection: [String], dismiss: Bool) {
        if let index = firstIndex(in: selection) {
            var next = selection
            if next.contains(id) {
                next.remove(at: index)
            } else {
                next[index] = id
            }
            return (next, !allowsMultiple)
        }
        if let index = selection.firstIndex(of: id) {
            var next = selection
            next.remove(at: index)
            return (next, false)
        }
        return allowsMultiple ? (selection + [id], false) : ([id], true)
    }
}

/// Middle elision by character count, for text placed where SwiftUI cannot truncate it: chips inside
/// `ChipRow`'s wrapping layout are sized at their ideal width, so a long unbroken id would push the pane wider
/// (D-54). Elsewhere `truncationMode(.middle)` does the same job against the real width.
public enum MiddleElision {
    /// The longest chip text in the inspector's control column (about 220 pt at the subtitle size).
    public static let chipLimit = 32

    /// `value` elided to ``chipLimit``.
    public static func chip(_ value: String) -> String {
        text(value, limit: chipLimit)
    }

    /// `text` unchanged when it fits `limit` characters, else its head and tail around "…".
    public static func text(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard text.count > limit else { return text }
        let kept = limit - 1
        let head = (kept + 1) / 2
        return String(text.prefix(head)) + "\u{2026}" + String(text.suffix(kept - head))
    }
}

public enum CapabilityPickerItems {
    /// The name for a stored capability string, falling back to the string itself.
    public static func name(for stored: String) -> String {
        Capability(string: stored).map { DeviceLabels.name(of: $0) } ?? stored
    }
}

/// What the closed Capability field shows (D-89, mockup 06 "The field closed" and "A capability the device no longer
/// has"): the capability's glyph and name; a placeholder before one is chosen; the warning glyph, the name kept and a
/// sentence under the field when the chosen device(s) cannot offer it.
public struct CapabilityFieldDisplay: Sendable, Hashable {
    public var glyph: String?
    public var title: String
    public var tone: DeviceFieldDisplay.Tone
    /// The line under the field when the capability cannot be used as chosen; it takes the "Now" line's place.
    public var warning: String?

    /// The field for the stored `selection` given the field's options `offered` (already filtered for the step)
    /// and the chosen devices' `scope`.
    public static func make(
        selection: String, offered: [Capability], scope: CapabilityListScope
    ) -> CapabilityFieldDisplay {
        guard !selection.isEmpty else {
            let none = offered.isEmpty && scope.devices.isEmpty
            return CapabilityFieldDisplay(
                title: none ? CapabilityListText.noCapabilities : CapabilityListText.placeholder, tone: .placeholder
            )
        }
        guard let capability = Capability(string: selection) else {
            return CapabilityFieldDisplay(
                glyph: DeviceFieldDisplay.warningGlyph, title: selection, tone: .warning,
                warning: "\u{201C}\(selection)\u{201D} is not a capability Sereno knows."
            )
        }
        var name = DeviceLabels.name(of: capability)
        var value: JSONValue?
        if case let .device(device) = scope {
            name = DeviceLabels.name(of: capability, on: device)
            value = device.value(of: capability)
        }
        if let warning = warning(capability, name: name, offered: offered, scope: scope) {
            return CapabilityFieldDisplay(
                glyph: DeviceFieldDisplay.warningGlyph, title: name, tone: .warning, warning: warning
            )
        }
        return CapabilityFieldDisplay(
            glyph: CapabilityListing.glyph(for: capability, value: value), title: name, tone: .normal
        )
    }

    private static func warning(
        _ capability: Capability, name: String, offered: [Capability], scope: CapabilityListScope
    ) -> String? {
        guard !offered.contains(capability) else { return nil }
        switch scope {
        case .none, .offered:
            // Before the Home loads the options are the standard list; nothing can be judged yet.
            guard offered != Capability.standard, offered != Capability.standard.filter(\.isWritable) else {
                return nil
            }
            return "\u{201C}\(name)\u{201D} is not offered by the chosen device."
        case let .device(device):
            if device.capabilities.contains(capability) {
                return "\(name) is read only on \(device.name), so this step cannot set it. Choose one of its Controls."
            }
            return "\(device.name) does not report \(name). Choose another capability, or another device."
        case let .several(devices):
            if devices.allSatisfy({ $0.capabilities.contains(capability) }) {
                return "\(name) is read only, so this step cannot set it. Choose one of the Controls."
            }
            return "Not every chosen device reports \(name). Choose another capability, or other devices."
        case .any:
            return "No device in this Home reports \(name). Choose another capability."
        }
    }
}
