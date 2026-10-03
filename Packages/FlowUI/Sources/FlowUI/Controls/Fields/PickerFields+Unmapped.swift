// Pure (UIKit-free) helpers behind the device and capability pickers: the `$device.<ref>` unmapped state
// (D-46) and the capability popup's names, details and sections (D-43).

import DeviceKit
import FlowFormat

/// An imported Flow whose device was left unmapped keeps the symbolic id `$device.<ref>` in its config (D-46).
public enum UnmappedRef {
    public static let message = "Choose one of your devices to finish the import."
    public static let summary = "Choose a device"

    /// The text after `$device.`, or `nil` when `id` is not a symbolic reference.
    public static func ref(in id: String) -> String? {
        guard id.hasPrefix(DeviceReference.prefix) else { return nil }
        return String(id.dropFirst(DeviceReference.prefix.count))
    }

    public static func chipTitle(_ ref: String) -> String {
        "Unmapped: \(ref)"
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

    /// The warnings under the control: the D-46 sentence for unmapped ids, the old one for other unknown ids.
    public static func messages(selection: [String], known: Set<String>) -> [String] {
        var result: [String] = []
        if firstIndex(in: selection) != nil {
            result.append(message)
        }
        if selection.contains(where: { ref(in: $0) == nil && !known.contains($0) }) {
            result.append("Some selected devices are not in this Home.")
        }
        return result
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

/// The capability popup's rows (D-43): names with the slug as detail; vendor characteristics last under "Vendor".
public enum CapabilityPickerItems {
    public static let vendorSection = "Vendor"

    public static func items(_ capabilities: [Capability]) -> [PopupItem<String>] {
        let order = Dictionary(uniqueKeysWithValues: Capability.standard.enumerated().map { ($1, $0) })
        var standard: [Capability] = []
        var vendor: [Capability] = []
        for capability in capabilities {
            if case .custom = capability {
                vendor.append(capability)
            } else {
                standard.append(capability)
            }
        }
        standard.sort { (order[$0] ?? .max) < (order[$1] ?? .max) }
        return standard.map {
            PopupItem($0.stringValue, title: DeviceLabels.name(of: $0), detail: $0.stringValue)
        } + vendor.map {
            PopupItem($0.stringValue, title: DeviceLabels.name(of: $0), detail: id(of: $0), section: vendorSection)
        }
    }

    /// The name for a stored capability string, falling back to the string itself.
    public static func name(for stored: String) -> String {
        Capability(string: stored).map { DeviceLabels.name(of: $0) } ?? stored
    }

    private static func id(of capability: Capability) -> String {
        if case let .custom(id) = capability {
            id
        } else {
            capability.stringValue
        }
    }
}
