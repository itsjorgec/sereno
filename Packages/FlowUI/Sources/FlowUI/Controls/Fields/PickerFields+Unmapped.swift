// Pure (UIKit-free) helpers behind the device and capability pickers: the `$device.<ref>` unmapped state
// (D-46) and the capability popup's names, details and sections (D-43).

import DeviceKit
import FlowFormat

/// An imported Flow whose device was left unmapped keeps the symbolic id `$device.<ref>` in its config (D-46).
public enum UnmappedRef {
    public static let message = "Choose one of your devices to finish the import."
    public static let summary = "Choose a device"
    public static let notInHome = "Some selected devices are not in this Home."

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
    /// The selected device ids the loaded Home does not have. An empty `known` means the device list has not
    /// loaded yet (HomeKit connects ~8 s after launch), so nothing is reported missing until it has (7c.7).
    public static func missing(selection: [String], known: Set<String>) -> [String] {
        guard !known.isEmpty else { return [] }
        return selection.filter { ref(in: $0) == nil && !known.contains($0) }
    }

    public static func messages(selection: [String], known: Set<String>) -> [String] {
        var result: [String] = []
        if firstIndex(in: selection) != nil {
            result.append(message)
        }
        if !missing(selection: selection, known: known).isEmpty {
            result.append(notInHome)
        }
        return result
    }

    /// A selected entry's chip text: "Unmapped: <ref>", the device's name, else the raw id elided in the middle
    /// so it never widens the inspector (D-54).
    public static func chipText(for id: String, devices: [Device]) -> String {
        if let unmapped = ref(in: id) {
            return MiddleElision.chip(chipTitle(unmapped))
        }
        if let device = devices.first(where: { $0.id.rawValue == id }) {
            return MiddleElision.chip(device.name)
        }
        return MiddleElision.chip(id)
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
