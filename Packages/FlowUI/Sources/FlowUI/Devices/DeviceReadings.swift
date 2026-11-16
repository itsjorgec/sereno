// DeviceReadings — the pure side of the Devices table's Controls and Readings cells (D-80, D-81, D-83). Every
// capability is a reading: its name and its value as `CapabilityValueFormatter` writes it. Controls holds the
// writable capabilities of D-109, Readings the rest in `Capability.standard` order with Battery last and Low battery
// beside it (ADR 0034 §3), then the custom capabilities the owner named ("<Name> <value> <unit>", D-132). A custom
// with no alias, a hidden alias and a custom whose treated alias already shows it under the standard capability do
// not appear (ADR 0037 §2, §3). A writable capability this device's HomeKit implementation marks read-only stays in
// Controls and
// reads "Read only" (D-113). `ReadingFitPlan` is D-81's "whole readings, then +N". No SwiftUI, so it is tested
// directly.

import DeviceKit
import FlowEngine
import FlowStore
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
    /// Whether a Flow can set it on this device: writable (D-109) and not marked read-only by the device's HomeKit
    /// implementation (``Device/canWrite(_:)``, D-113).
    var canWrite = false

    var id: String {
        capability.stringValue
    }

    /// A custom capability the owner named (D-132).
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
            return "\(name) · \(text) · Custom capability, named in Sereno"
        }
        return "\(name) · \(text) · " + (canWrite ? "A Flow can set it" : "Read only")
    }
}

/// The content of one Controls or Readings cell.
struct DeviceReadingCell: Hashable, Sendable {
    var readings: [DeviceReading]
    /// Lines counted after the readings in the "+N" tooltip. Empty since D-132 (an unnamed custom is left out of the
    /// cells); the device picker's row still passes its own.
    var unnamedOthers: [String] = []

    var isEmpty: Bool {
        readings.isEmpty && unnamedOthers.isEmpty
    }

    /// Every reading with its name, one per line: the "+N" tooltip (D-81).
    var tooltip: String {
        (readings.map(\.label) + unnamedOthers).joined(separator: "\n")
    }
}

enum DeviceReadings {
    /// The Controls cell: the device's writable capabilities (D-109) in `Capability.standard` order; the capability a
    /// Capability filter names leads (D-104, `lead(for:in:)`).
    static func controls(of device: Device, lead: Capability? = nil) -> DeviceReadingCell {
        let readings = standard(of: device).filter(\.isWritable).map { reading($0, on: device) }
        return DeviceReadingCell(readings: leading(readings, lead))
    }

    /// The Readings cell: the device's other standard capabilities in `Capability.standard` order with Battery
    /// last and Low battery beside it (ADR 0034 §3), then the custom capabilities the owner named in Sereno (D-132).
    /// The capability a Capability filter names leads (D-104).
    static func readings(of device: Device, lead: Capability? = nil) -> DeviceReadingCell {
        let standard = standard(of: device).filter { !$0.isWritable }
        let ordered = standard.filter { !batteryLast.contains($0) } + batteryLast.filter(standard.contains)
        let named = namedCustoms(of: device)
        let readings = (ordered + named).map { reading($0, on: device) }
        return DeviceReadingCell(readings: leading(readings, lead))
    }

    /// The custom capabilities of `device` with an alias, not hidden and not shown through a treated alias, in the
    /// device's order (D-132).
    static func namedCustoms(of device: Device) -> [Capability] {
        device.capabilities.filter { capability in
            capability.isVendor && device.capabilityAliases[capability] != nil
                && DeviceLabels.isShown(capability, on: device)
        }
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
            text: value.map { DeviceValueFormatter.format($0, for: capability, on: device) }
                ?? DeviceValueFormatter.placeholder,
            value: value,
            canWrite: device.canWrite(capability)
        )
    }

    /// The readings that close the Readings cell, in this order (ADR 0034 §3).
    static let batteryLast: [Capability] = [.battery, .lowBattery]

    /// Whether HomeKit gave `capability` a name of its own on `device` (D-71).
    static func isNamed(_ capability: Capability, on device: Device) -> Bool {
        guard let name = device.capabilityNames[capability.stringValue] else { return false }
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The device's standard capabilities in `Capability.standard` order, a treated alias's included, a hidden one's
    /// left out (ADR 0037 §2, §3).
    private static func standard(of device: Device) -> [Capability] {
        let present = Set(device.capabilities)
        return Capability.standard.filter { present.contains($0) && !device.isHidden($0) }
    }

    private static func leading(_ readings: [DeviceReading], _ lead: Capability?) -> [DeviceReading] {
        guard let lead else { return readings }
        return readings.filter { $0.capability == lead } + readings.filter { $0.capability != lead }
    }

    // MARK: Lead (D-104)

    /// The capability that leads the Controls and Readings cells: the one capability of `devices` that the table's
    /// Capability filters name. Only the filters that pick capabilities count ("is", "contains"); a capability is
    /// named when one of its names in the table (as the Capability column writes them) passes the filter, by the
    /// same rule the filter uses. Zero or several named capabilities lead nothing.
    static func lead(for filters: [RowFilter], in devices: [Device]) -> Capability? {
        let picking = filters.filter { $0.column == "capability" && [.equals, .contains].contains($0.op) }
        guard !picking.isEmpty else { return nil }
        var names: [Capability: Set<String>] = [:]
        for device in devices {
            for capability in device.capabilities {
                names[capability, default: []].insert(DeviceLabels.name(of: capability, on: device))
            }
        }
        let named = names.filter { _, names in
            picking.contains { filter in
                TableFilterMatcher.matches(filter, type: .text, value: .texts(Array(names)), now: .distantPast)
            }
        }
        return named.count == 1 ? named.first?.key : nil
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
