// CapabilityListing — the pure side of the capability list opened from the Capability field (D-89, mockup 06 "Choosing
// the capability"): groups Controls, Readings, Other in that order, each row the capability's glyph, name and live
// value on the chosen device. In a Device Action what cannot be set is listed dimmed with the reason, never hidden.
// Several devices list what they all share and, under "Not on every device", what some lack ("2 of 3"); "Any device"
// lists every capability some device reports with how many report it. A stored capability the device does not have
// stays at the top, struck through. A Control the chosen device's HomeKit implementation marks read-only stays under
// Controls and reads "Read only" (D-113); a Device Action cannot choose it. The footer names the highlighted row's
// identifier and kind of value. Aliases (ADR 0037, D-132): a named custom reads its name with its unit and the
// "Custom" pill under Other, a treated one sits in its standard group with the pill, an unnamed custom says "not
// named", a hidden one is not listed, and the list ends with "Name custom capabilities…". UIKit-free and SwiftUI-free
// so `swift test` covers it.

import DeviceKit
import FlowEngine
import Foundation

/// Which devices the list describes.
public enum CapabilityListScope: Sendable, Hashable {
    /// Nothing chosen, or the Home has not loaded: the standard capabilities, without values.
    case none
    /// A given list without values (a control used outside the inspector, previews).
    case offered([Capability])
    /// One chosen device of the Home.
    case device(Device)
    /// Several chosen devices (Device Action), all present in the Home.
    case several([Device])
    /// "Any device" (Device Event): every device of the Home.
    case any([Device])

    /// The scope for the stored device `selection` against the Home's `devices`.
    public static func make(selection: [String], devices: [Device]) -> CapabilityListScope {
        guard !devices.isEmpty, !selection.isEmpty else { return .none }
        if AnyDeviceChoice.isAny(selection) {
            return .any(devices)
        }
        let chosen = selection.compactMap { id in devices.first { $0.id.rawValue == id } }
        switch chosen.count {
        case 0: return .none
        case 1: return .device(chosen[0])
        default: return .several(chosen)
        }
    }

    /// The devices the scope covers.
    public var devices: [Device] {
        switch self {
        case .none, .offered: []
        case let .device(device): [device]
        case let .several(list), let .any(list): list
        }
    }
}

/// One row: a capability with its value on the chosen device(s).
public struct CapabilityListRow: Identifiable, Sendable, Hashable {
    public enum Value: Sendable, Hashable {
        /// Nothing to show (no device chosen).
        case none
        /// One device's reading, as the Devices table writes it.
        case reading(text: String, raw: JSONValue?)
        /// Several devices or "Any device": "40% to 75%", "3 on", "12 devices", "2 of 3".
        case summary(String)
        /// A stored capability the device does not report.
        case gone
    }

    public var capability: Capability
    public var name: String
    public var value: Value
    /// The row can be chosen; a dimmed row says why in its section's help and its spoken label.
    public var isChoosable: Bool
    /// The values are last known ones (an unreachable device) or counts: secondary text.
    public var isQuiet: Bool
    /// Why the row cannot be chosen, for VoiceOver ("read only, cannot be set").
    public var reason: String?
    /// A Control the chosen device(s) mark read-only (D-113): its value reads "… · Read only".
    public var isReadOnly = false
    /// An alias stands behind the row (a named custom, or a standard capability a treated alias gives): the
    /// "Custom" pill (D-132).
    public var isCustom = false
    /// A named custom's unit, shown after its name ("Consumption · W · Custom", D-132).
    public var unit: String?
    /// A custom with no alias: its name (HomeKit's, or the D-89 fallback) reads in `textSecondary` with "not named"
    /// (D-132).
    public var isUnnamed = false

    public var id: String {
        capability.stringValue
    }

    /// The value as text ("75%", "12 devices", "not on this device", "Clockwise · Read only"); empty when there
    /// is none.
    public var valueText: String {
        let text = switch value {
        case .none: ""
        case let .reading(text, _): text
        case let .summary(text): text
        case .gone: CapabilityListText.notOnDevice
        }
        guard isReadOnly else { return text }
        return text.isEmpty ? CapabilityListText.readOnly : text + " · " + CapabilityListText.readOnly
    }

    /// What VoiceOver reads: "Brightness, 75%." then the reason.
    public var spoken: String {
        var parts = [name]
        if isCustom {
            parts.append(DeviceLabels.customPill)
        } else if isUnnamed {
            parts.append(CapabilityListText.notNamed)
        }
        if !valueText.isEmpty {
            parts.append(valueText)
        }
        var text = parts.joined(separator: ", ") + "."
        if let reason {
            text += " " + reason.prefix(1).uppercased() + reason.dropFirst() + "."
        }
        return text
    }
}

/// A group of the list.
public struct CapabilityListSection: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// The stored capability the device lacks, alone at the top without a heading.
        case gone
        case controls
        case readings
        case other
        /// Several devices: what some of them lack.
        case notShared
    }

    public var kind: Kind
    public var title: String
    public var help: String?
    public var rows: [CapabilityListRow]

    public var id: Kind {
        kind
    }
}

/// The words of the capability list and the "Now" line (D-89, D-90).
public enum CapabilityListText {
    public static let controls = "Controls"
    public static let readings = "Readings"
    public static let other = "Other"
    public static let notShared = "Not on every device"
    public static let notOnDevice = "not on this device"
    public static let nothingToSet = "Nothing on this device can be set."
    public static let searchPlaceholder = "Search capabilities"
    public static let placeholder = "Choose a capability…"
    public static let noCapabilities = "No capabilities"
    /// Beside a custom capability the owner has not named (D-132).
    public static let notNamed = "not named"
    /// The list's last row, which opens Settings › Custom capabilities (D-132).
    public static let nameCustom = "Name custom capabilities\u{2026}"

    static func controlsHelp(_ mode: DevicePickerMode, shared: Int?) -> String {
        if let shared {
            return "on all \(shared) devices"
        }
        return mode == .action ? "this step can set these" : "a Flow can set these"
    }

    static func readingsHelp(_ mode: DevicePickerMode) -> String {
        mode == .action ? "read only, cannot be set" : "read only"
    }

    static func otherHelp(_ mode: DevicePickerMode) -> String {
        mode == .action ? "cannot be set" : "as HomeKit sends them"
    }

    static let notSharedHelp = "cannot be chosen"

    /// The word of a Control the device marks read-only (DESIGN §10, D-113).
    public static let readOnly = "Read only"
    /// Its reason in a Device Action.
    static let readOnlyOnDevice = "read only on this device, cannot be set"

    /// "No device matches “x”."
    static func noMatch(_ query: String) -> String {
        "No capability matches \u{201C}\(query)\u{201D}."
    }
}

/// The list's content (``CapabilityListing/make(scope:mode:selection:query:)``).
public struct CapabilityListing: Sendable, Hashable {
    public var sections: [CapabilityListSection]
    /// "Nothing on this device can be set." above a Device Action's list of a device without Controls.
    public var note: String?
    /// The search matched nothing.
    public var empty: String?
    /// Whether the search field shows: the list is long (mockup "This list is long enough to need a search").
    public var showsSearch: Bool
    /// Whether the list ends with "Name custom capabilities…", which opens Settings › Custom capabilities (D-132):
    /// every list the inspector opens, not a given list without devices (`.offered`).
    public var showsNameCustom = false

    /// Rows in order, those the keyboard can reach first-class: every row of every section.
    public var rows: [CapabilityListRow] {
        sections.flatMap(\.rows)
    }

    /// The rows ↑ ↓ walk: choosable ones only (headings and dimmed rows are skipped).
    public var targets: [String] {
        rows.filter(\.isChoosable).map(\.id)
    }

    /// From this many rows on, the list gets a search field.
    public static let searchThreshold = 10

    // MARK: - Building

    /// The list for `scope` in `mode` (a Device Action dims what cannot be set), with the stored `selection`
    /// (a capability string) and the search `query`.
    public static func make(
        scope: CapabilityListScope,
        mode: DevicePickerMode,
        selection: String = "",
        query: String = ""
    ) -> CapabilityListing {
        var sections = groups(scope: scope, mode: mode)
        let total = sections.reduce(0) { $0 + $1.rows.count }
        let selection = resolvedSelection(selection, devices: scope.devices)
        let stored = Capability(string: selection)
        let offered = Set(sections.flatMap(\.rows).map(\.capability))
        if let stored, !selection.isEmpty, !offered.contains(stored), !scope.devices.isEmpty {
            let name = scope.devices.first.map { DeviceLabels.name(of: stored, on: $0) } ?? DeviceLabels
                .name(of: stored)
            sections.insert(CapabilityListSection(kind: .gone, title: "", rows: [CapabilityListRow(
                capability: stored, name: name, value: .gone, isChoosable: false, isQuiet: true,
                reason: CapabilityListText.notOnDevice
            )]), at: 0)
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty {
            sections = sections.compactMap { section in
                var section = section
                section.rows = section.rows.filter {
                    $0.name.localizedCaseInsensitiveContains(needle)
                        || $0.capability.stringValue.localizedCaseInsensitiveContains(needle)
                }
                return section.rows.isEmpty ? nil : section
            }
        }
        let hasControls = sections.contains { $0.kind == .controls && $0.rows.contains(where: \.isChoosable) }
        let note: String? = if mode == .action, case .device = scope, !hasControls, needle.isEmpty {
            CapabilityListText.nothingToSet
        } else {
            nil
        }
        let isOffered = if case .offered = scope {
            true
        } else {
            false
        }
        return CapabilityListing(
            sections: sections, note: note,
            empty: !needle.isEmpty && sections.isEmpty ? CapabilityListText.noMatch(needle) : nil,
            showsSearch: total >= searchThreshold || !needle.isEmpty,
            showsNameCustom: !isOffered
        )
    }

    /// `selection` as the capability it names on `devices`: a legacy `custom(<UUID>)` every one of them resolves to
    /// the same capability it reports (ADR 0034 §7, ``Device/resolvedCapability(_:)``) is that capability, not a
    /// struck-through "not on this device" row; anything else is kept.
    static func resolvedSelection(_ selection: String, devices: [Device]) -> String {
        guard !devices.isEmpty, let stored = Capability(string: selection), case .custom = stored else {
            return selection
        }
        let resolved = Set(devices.map { $0.resolvedCapability(stored) })
        guard resolved.count == 1, let only = resolved.first.flatMap(\.self) else { return selection }
        return only.stringValue
    }

    private static func groups(scope: CapabilityListScope, mode: DevicePickerMode) -> [CapabilityListSection] {
        switch scope {
        case .none:
            return grouped(Capability.standard, mode: mode, shared: nil) { capability in
                Described(DeviceLabels.name(of: capability), .none, false)
            }
        case let .offered(list):
            return grouped(order(list), mode: .trigger, shared: nil) { capability in
                Described(DeviceLabels.name(of: capability), .none, false)
            }
        case let .device(device):
            let present = Set(device.capabilities)
            let standard = Capability.standard.filter(present.contains)
            let others = unique(device.capabilities.filter(\.isVendor))
            let listed = (standard + others).filter { DeviceLabels.isShown($0, on: device) }
            return grouped(
                listed,
                mode: mode,
                shared: nil,
                readOnly: device.readOnlyCapabilities.contains
            ) { capability in
                let reading = DeviceReadings.reading(capability, on: device)
                return Described(
                    reading.name, .reading(text: reading.text, raw: reading.value), !device.reachable,
                    marks: marks(capability, [device])
                )
            }
        case let .several(devices):
            let shared = CapabilityFilter.options(chosen: devices).filter { isListed($0, on: devices) }
            let readOnly = Set(devices.flatMap(\.readOnlyCapabilities))
            var sections = grouped(order(shared), mode: mode, shared: devices.count, readOnly: readOnly.contains) {
                Described(
                    name($0, devices), .summary(spread($0, on: devices)), true, marks: marks($0, devices)
                )
            }
            let some = order(unique(devices.flatMap(\.capabilities)).filter {
                !shared.contains($0) && isListed($0, on: devices)
            })
            if !some.isEmpty {
                sections.append(CapabilityListSection(
                    kind: .notShared, title: CapabilityListText.notShared, help: CapabilityListText.notSharedHelp,
                    rows: some.map { capability in
                        let count = devices.filter { $0.capabilities.contains(capability) }.count
                        var row = CapabilityListRow(
                            capability: capability, name: name(capability, devices),
                            value: .summary("\(count) of \(devices.count)"), isChoosable: false, isQuiet: true,
                            reason: CapabilityListText.notSharedHelp
                        )
                        marks(capability, devices).apply(to: &row)
                        return row
                    }
                ))
            }
            return sections
        case let .any(devices):
            let union = order(AnyDeviceChoice.capabilities(across: devices)).filter { isListed($0, on: devices) }
            return grouped(union, mode: mode, shared: nil) { capability in
                let count = devices.filter { $0.capabilities.contains(capability) }.count
                return Described(
                    name(capability, devices), .summary(DeviceListing.countText(count)), true,
                    marks: marks(capability, devices)
                )
            }
        }
    }

    /// What a row says about the alias behind it (D-132).
    struct Marks: Hashable {
        var isCustom = false
        var unit: String?
        var isUnnamed = false

        func apply(to row: inout CapabilityListRow) {
            row.isCustom = isCustom
            row.unit = unit
            row.isUnnamed = isUnnamed
        }
    }

    /// The pill, unit and "not named" of `capability` on `devices` (D-132): an alias on any of them gives the pill
    /// (and a custom's unit); a custom without one reads "not named". Aliases are per characteristic, so every device
    /// with the custom agrees.
    static func marks(_ capability: Capability, _ devices: [Device]) -> Marks {
        if let alias = devices.lazy.compactMap({ $0.alias(for: capability) }).first {
            return Marks(isCustom: true, unit: capability.isVendor ? alias.unit : nil)
        }
        return Marks(isUnnamed: capability.isVendor)
    }

    /// Whether `capability` is listed for `devices` (D-132): shown on at least one device that has it, so a hidden
    /// alias, and a custom every such device already shows through a treated alias, are left out.
    static func isListed(_ capability: Capability, on devices: [Device]) -> Bool {
        devices.contains { $0.capabilities.contains(capability) && DeviceLabels.isShown(capability, on: $0) }
    }

    /// A row's name, value, whether its value reads quieter, and its alias marks.
    private struct Described {
        var name: String
        var value: CapabilityListRow.Value
        var quiet: Bool
        var marks: Marks

        init(_ name: String, _ value: CapabilityListRow.Value, _ quiet: Bool, marks: Marks = Marks()) {
            self.name = name
            self.value = value
            self.quiet = quiet
            self.marks = marks
        }
    }

    /// Controls, Readings (Battery last), Other; in a Device Action only Controls can be chosen, and not one a
    /// chosen device marks read-only (`readOnly`, D-113).
    private static func grouped(
        _ capabilities: [Capability],
        mode: DevicePickerMode,
        shared: Int?,
        readOnly isReadOnly: (Capability) -> Bool = { _ in false },
        describe: (Capability) -> Described
    ) -> [CapabilityListSection] {
        func row(_ capability: Capability, choosable: Bool, reason: String?) -> CapabilityListRow {
            let described = describe(capability)
            var row = CapabilityListRow(
                capability: capability, name: described.name, value: described.value, isChoosable: choosable,
                isQuiet: described.quiet, reason: choosable ? nil : reason
            )
            described.marks.apply(to: &row)
            return row
        }
        let groups = Groups(capabilities)
        let (controls, readings, others) = (groups.controls, groups.readings, groups.others)
        let readOnly = mode == .trigger
        var sections: [CapabilityListSection] = []
        if !controls.isEmpty {
            sections.append(CapabilityListSection(
                kind: .controls, title: CapabilityListText.controls,
                help: CapabilityListText.controlsHelp(mode, shared: shared),
                rows: controls.map { capability in
                    guard isReadOnly(capability) else { return row(capability, choosable: true, reason: nil) }
                    var control = row(capability, choosable: readOnly, reason: CapabilityListText.readOnlyOnDevice)
                    control.isReadOnly = true
                    return control
                }
            ))
        }
        if !readings.isEmpty {
            let help = CapabilityListText.readingsHelp(mode)
            sections.append(CapabilityListSection(
                kind: .readings, title: CapabilityListText.readings, help: help,
                rows: readings.map { row($0, choosable: readOnly, reason: help) }
            ))
        }
        if !others.isEmpty {
            let help = CapabilityListText.otherHelp(mode)
            sections.append(CapabilityListSection(
                kind: .other, title: CapabilityListText.other, help: help,
                rows: others.map { row($0, choosable: readOnly, reason: help) }
            ))
        }
        return sections
    }

    /// Controls, Readings (Battery last) and Other characteristics of a list, each in the given order.
    private struct Groups {
        var controls: [Capability]
        var readings: [Capability]
        var others: [Capability]

        init(_ capabilities: [Capability]) {
            controls = capabilities.filter { !$0.isVendor && $0.isWritable }
            let standard = capabilities.filter { !$0.isVendor && !$0.isWritable }
            readings = standard.filter { !DeviceReadings.batteryLast.contains($0) }
                + DeviceReadings.batteryLast.filter(standard.contains)
            others = capabilities.filter(\.isVendor)
        }
    }

    /// `capabilities` in the order the list shows them: Controls, Readings, Other, each in ``order(_:)``.
    static func listOrder(_ capabilities: [Capability]) -> [Capability] {
        let groups = Groups(order(capabilities))
        return groups.controls + groups.readings + groups.others
    }

    /// Standard capabilities in `Capability.standard` order, then the others as given.
    static func order(_ capabilities: [Capability]) -> [Capability] {
        let present = Set(capabilities)
        return Capability.standard.filter(present.contains) + unique(capabilities.filter(\.isVendor))
    }

    private static func unique(_ capabilities: [Capability]) -> [Capability] {
        var seen = Set<Capability>()
        return capabilities.filter { seen.insert($0).inserted }
    }

    /// The capability's name: the owner's alias on the first device that has one (D-132), else HomeKit's own on the
    /// first device that names it.
    private static func name(_ capability: Capability, _ devices: [Device]) -> String {
        let named = devices.first { $0.capabilityAliases[capability] != nil }
            ?? devices.first { DeviceReadings.isNamed(capability, on: $0) }
        return named.map { DeviceLabels.name(of: capability, on: $0) } ?? DeviceLabels.name(of: capability)
    }

    /// Several devices' values in one phrase: numbers as "40% to 75%" (one value when they agree), other values
    /// as counts ("3 on", "2 on, 1 off"); "—" when none has reported one.
    static func spread(_ capability: Capability, on devices: [Device]) -> String {
        let values = devices.compactMap { $0.value(of: capability) }.filter { !$0.isNull }
        guard !values.isEmpty else { return DeviceValueFormatter.placeholder }
        if case .number = capability.valueKind {
            let numbers = values.compactMap(\.doubleValue)
            if numbers.count == values.count, let low = numbers.min(), let high = numbers.max() {
                let lowText = DeviceValueFormatter.format(.number(low), for: capability)
                return low == high ? lowText : lowText + " to " + DeviceValueFormatter.format(
                    .number(high),
                    for: capability
                )
            }
        }
        return counts(values, capability).map { "\($0.count) \($0.text.lowercased())" }.joined(separator: ", ")
    }

    /// Distinct formatted values with how many devices have each, most first, then by text.
    static func counts(_ values: [JSONValue], _ capability: Capability) -> [(text: String, count: Int)] {
        var counts: [String: Int] = [:]
        for value in values {
            counts[DeviceValueFormatter.format(value, for: capability), default: 0] += 1
        }
        return counts.map { (text: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.text < $1.text }
    }

    // MARK: - Footer

    /// The footer for the highlighted row: its identifier and kind of value ("brightness · number, 0 to 100%";
    /// "1B1515F2-… · HomeKit characteristic").
    public static func footer(for capability: Capability) -> (identifier: String, kind: String) {
        if case let .custom(id) = capability {
            return (id, "HomeKit characteristic")
        }
        return (capability.stringValue, kindText(capability))
    }

    /// The kind of value in words (mockup 06 `CAP[…].kind`).
    static func kindText(_ capability: Capability) -> String {
        switch capability.valueKind {
        case .boolean: return "true or false"
        case let .number(unit, min, max):
            let suffix = unit.map { $0 == "%" ? "%" : " " + $0 } ?? ""
            if let min, let max {
                return "number, \(CapabilityValueFormatter.numberText(min)) to "
                    + "\(CapabilityValueFormatter.numberText(max))\(suffix)"
            }
            return unit.map { "number, in \($0)" } ?? "number"
        case let .enumeration(values):
            return values.count == 2 ? "\(values[0]) or \(values[1])" : "one of \(values.count) states"
        case .object: return "hue, saturation, brightness"
        case .event: return "a press"
        case .any: return "as HomeKit sends it"
        }
    }

    /// The SF Symbol before a capability's name: its reading glyph (Battery by level), a palette for Color, a cube
    /// for an Other characteristic (mockup `G.cube`).
    public static func glyph(for capability: Capability, value: JSONValue? = nil) -> String {
        if capability.isVendor {
            return "cube"
        }
        return DeviceLabels.symbol(for: capability, value: value) ?? "paintpalette"
    }
}

/// The capability list's keyboard (D-89, the device picker's model): ↑ ↓ move through choosable rows, skipping
/// headings and dimmed rows, clamped at the ends; ↩ chooses and closes; one ⎋ closes.
enum CapabilityListKeys {
    /// Where the highlight starts: the chosen row when it can be chosen, else the first choosable row.
    static func initial(_ listing: CapabilityListing, selection: String) -> String? {
        let targets = listing.targets
        return targets.contains(selection) ? selection : targets.first
    }

    /// The highlight after ↑ (`delta` -1) or ↓ (+1); from nothing ↓ takes the first and ↑ the last.
    static func move(_ current: String?, by delta: Int, in listing: CapabilityListing) -> String? {
        let targets = listing.targets
        guard !targets.isEmpty else { return nil }
        guard let current, let index = targets.firstIndex(of: current) else {
            return delta < 0 ? targets.last : targets.first
        }
        return targets[max(0, min(targets.count - 1, index + delta))]
    }

    /// The highlight kept across a new listing (a search, a live value): the same row when it is still there.
    static func keep(_ current: String?, in listing: CapabilityListing) -> String? {
        let targets = listing.targets
        if let current, targets.contains(current) {
            return current
        }
        return targets.first
    }

    /// ↩: the capability to store, `nil` when the highlight cannot be chosen (the list then only closes).
    static func submit(_ current: String?, in listing: CapabilityListing) -> String? {
        guard let current, listing.targets.contains(current) else { return nil }
        return current
    }
}
