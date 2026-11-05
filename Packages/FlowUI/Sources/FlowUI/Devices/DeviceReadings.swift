// DeviceReadings — the pure side of the Devices table's Controls and Readings cells (D-80, D-81, D-83). Every
// capability is a reading: its name and its value as `CapabilityValueFormatter` writes it. Controls holds the
// writable capabilities of D-31, Readings the rest in `Capability.standard` order with Battery last, then the other
// characteristics HomeKit names ("Name value"); unnamed ones are only counted ("+2 other"). `ReadingFitPlan` is
// D-81's "whole readings, then +N". No SwiftUI, so it is tested directly.

import DeviceKit
import FlowEngine
import Foundation

/// One reading in a Controls or Readings cell.
struct DeviceReading: Identifiable, Hashable, Sendable {
    let capability: Capability
    /// The capability's name on this device: tooltip, accessibility label and the "+N" list.
    let name: String
    /// The value as `CapabilityValueFormatter` writes it ("72%", "Secured", "—").
    let text: String
    /// The raw value, `nil` when the device has not reported one.
    let value: JSONValue?

    var id: String {
        capability.stringValue
    }

    /// A characteristic with no standard capability, shown because HomeKit names it (D-83).
    var isOther: Bool {
        capability.isVendor
    }

    /// The spoken label and the "+N" line: "Brightness 75%".
    var label: String {
        "\(name) \(text)"
    }

    /// The reading's tooltip (mockup 05 "Pointer over a reading"): its name, its value, what a Flow can do with it.
    var tooltip: String {
        if isOther {
            return "\(name) · \(text) · Not a standard capability, shown as HomeKit sends it"
        }
        return "\(name) · \(text) · " + (capability.isWritable ? "A Flow can set it" : "Read only")
    }
}

/// The content of one Controls or Readings cell.
struct DeviceReadingCell: Hashable, Sendable {
    var readings: [DeviceReading]
    /// Other characteristics HomeKit gives no name for: counted, never shown one by one (D-83). Each line is
    /// "Vendor characteristic · 1B1515F2 0" for the "+N" tooltip.
    var unnamedOthers: [String]

    var isEmpty: Bool {
        readings.isEmpty && unnamedOthers.isEmpty
    }

    /// Every reading with its name, one per line: the "+N" tooltip (D-81).
    var tooltip: String {
        (readings.map(\.label) + unnamedOthers).joined(separator: "\n")
    }
}

/// What the Capability filter can be set to (D-86): one standard capability, or every other characteristic.
public enum DeviceCapabilityFilter: Hashable, Sendable {
    case capability(Capability)
    case other
}

enum DeviceReadings {
    /// The Controls cell: the device's writable capabilities (D-31) in `Capability.standard` order; a filtered
    /// capability leads (D-86).
    static func controls(of device: Device, lead: DeviceCapabilityFilter? = nil) -> DeviceReadingCell {
        let readings = standard(of: device).filter(\.isWritable).map { reading($0, on: device) }
        return DeviceReadingCell(readings: leading(readings, lead), unnamedOthers: [])
    }

    /// The Readings cell: the device's other standard capabilities in `Capability.standard` order with Battery
    /// last, then the characteristics HomeKit names, then the unnamed ones as a count. A filtered capability, or
    /// the named other characteristics under "Other characteristics", lead (D-86).
    static func readings(of device: Device, lead: DeviceCapabilityFilter? = nil) -> DeviceReadingCell {
        let standard = standard(of: device).filter { !$0.isWritable }
        let ordered = standard.filter { $0 != .battery } + standard.filter { $0 == .battery }
        var readings = ordered.map { reading($0, on: device) }
        var unnamed: [String] = []
        for capability in device.capabilities where capability.isVendor {
            let reading = reading(capability, on: device)
            if isNamed(capability, on: device) {
                readings.append(reading)
            } else {
                unnamed.append(reading.label)
            }
        }
        return DeviceReadingCell(readings: leading(readings, lead), unnamedOthers: unnamed)
    }

    /// Whether `device` reports nothing with a standard capability.
    static func hasNoStandardCapability(_ device: Device) -> Bool {
        !device.capabilities.contains { !$0.isVendor }
    }

    static func reading(_ capability: Capability, on device: Device) -> DeviceReading {
        let value = device.value(of: capability)
        return DeviceReading(
            capability: capability,
            name: DeviceLabels.name(of: capability, on: device),
            text: value.map { DeviceValueFormatter.format($0, for: capability) } ?? DeviceValueFormatter.placeholder,
            value: value
        )
    }

    /// Whether HomeKit gave `capability` a name of its own on `device` (D-71).
    static func isNamed(_ capability: Capability, on device: Device) -> Bool {
        guard let name = device.capabilityNames[capability.stringValue] else { return false }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func standard(of device: Device) -> [Capability] {
        let present = Set(device.capabilities)
        return Capability.standard.filter(present.contains)
    }

    private static func leading(_ readings: [DeviceReading], _ lead: DeviceCapabilityFilter?) -> [DeviceReading] {
        guard let lead else { return readings }
        let leads: (DeviceReading) -> Bool = switch lead {
        case let .capability(capability): { $0.capability == capability }
        case .other: { $0.isOther }
        }
        return readings.filter(leads) + readings.filter { !leads($0) }
    }
}

/// The "+N" layout of a cell (D-81, D-79's approach): whole readings only, as many as fit, then one overflow item.
enum ReadingFitPlan {
    /// The trailing item of a cell that does not show everything.
    struct Overflow: Hashable, Sendable {
        /// "+3"; "+2 other" when only other characteristics are folded; "2 other" when nothing else is shown.
        let label: String
        /// Whether only other characteristics are folded (neutral text rather than the "+N" chip).
        let isOtherOnly: Bool
    }

    /// The readings to try, widest first: every reading, …, none.
    static func candidates(for cell: DeviceReadingCell) -> [Int] {
        Array((0 ... cell.readings.count).reversed())
    }

    /// The first `visible` readings (clamped) and the overflow item for the rest plus the unnamed count.
    static func plan(_ cell: DeviceReadingCell, visible: Int) -> (shown: [DeviceReading], overflow: Overflow?) {
        let count = max(0, min(visible, cell.readings.count))
        let hidden = cell.readings.dropFirst(count)
        let folded = hidden.count + cell.unnamedOthers.count
        guard folded > 0 else { return (cell.readings, nil) }
        let otherOnly = hidden.allSatisfy(\.isOther)
        let label = if otherOnly {
            (count == 0 ? "" : "+") + "\(folded) other"
        } else {
            "+\(folded)"
        }
        return (Array(cell.readings.prefix(count)), Overflow(label: label, isOtherOnly: otherOnly))
    }
}
