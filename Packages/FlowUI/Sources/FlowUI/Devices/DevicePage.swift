// DevicePage — the pure side of the device page (D-85, mockup 05 "Chosen design"): its sections (Controls,
// Readings, Other characteristics; an empty one is left out), the Flows that use the device ("Used in Flows"), the
// previous / next order of the table, and the per-capability menu. No SwiftUI, so it is tested directly.

import DeviceKit
import FlowEngine
import Foundation

// MARK: - Sections

/// One of the three capability sections of the page, in page order (D-85).
enum DevicePageSectionKind: String, CaseIterable, Hashable, Sendable {
    case controls
    case readings
    case other

    var title: String {
        switch self {
        case .controls: "Controls"
        case .readings: "Readings"
        case .other: "Other characteristics"
        }
    }

    /// The one line saying what a Flow can do with them (D-85: "set", "start when it changes"; never "read" until
    /// ADR 0033 is accepted).
    var help: String {
        switch self {
        case .controls: "A Flow can set these, and can start when they change."
        case .readings: "A Flow can start when these change."
        case .other: "Not standard capabilities, shown as HomeKit sends them. A Flow can start when one changes."
        }
    }
}

struct DevicePageSection: Identifiable, Hashable, Sendable {
    let kind: DevicePageSectionKind
    let capabilities: [Capability]

    var id: DevicePageSectionKind {
        kind
    }
}

enum DevicePageLayout {
    /// The page's capability sections in order: Controls (the writable capabilities of D-31), Readings (the other
    /// standard ones, Battery last, D-80), Other characteristics (every `custom(…)`, named or not, D-83). Empty
    /// sections are left out.
    static func sections(of device: Device) -> [DevicePageSection] {
        let controls = DeviceReadings.controls(of: device).readings.map(\.capability)
        let readings = DeviceReadings.readings(of: device).readings.filter { !$0.isOther }.map(\.capability)
        // A custom stays in Other unless its alias is hidden or treated as a standard capability (D-132).
        let other = device.capabilities.filter { $0.isVendor && DeviceLabels.isShown($0, on: device) }
        return [
            DevicePageSection(kind: .controls, capabilities: controls),
            DevicePageSection(kind: .readings, capabilities: readings),
            DevicePageSection(kind: .other, capabilities: other),
        ].filter { !$0.capabilities.isEmpty }
    }

    /// The characteristic's id inside `custom(…)`; `nil` for a standard capability.
    /// The Settings deep link of the Custom capabilities pane (`SettingsPane.init(deepLink:)`, ADR 0037 §8).
    static let customCapabilitiesLink = "custom-capabilities"

    static func characteristicID(of capability: Capability) -> String? {
        if case let .custom(id) = capability {
            return id
        }
        return nil
    }

    /// The row's name: the capability's name; a custom reads the owner's alias, else HomeKit's name when it gives
    /// one, else "Characteristic" and the first 8 characters of its id (D-89, D-132; the word "Other" stays the
    /// group's).
    static func name(of capability: Capability, on device: Device) -> String {
        DeviceLabels.name(of: capability, on: device)
    }

    /// The line under an unnamed custom's name (D-132): "HomeKit's name · not named in Sereno" when HomeKit names it,
    /// else the full UUID in monospace; `nil` for a named custom and every standard capability.
    static func unnamedLine(of capability: Capability, on device: Device) -> DevicePageUnnamedLine? {
        guard let id = characteristicID(of: capability), device.capabilityAliases[capability] == nil else {
            return nil
        }
        return DeviceReadings.isNamed(capability, on: device) ? .homeKitName : .identifier(id)
    }

    /// "Light in Dining Room", "Unknown type in Living Room", "Lock" (no room).
    static func typeAndRoom(of device: Device) -> String {
        let type = DeviceTableListing.isOtherAccessory(device) || device.type == .unknown
            ? "Unknown type" : DeviceLabels.typeName(device.type)
        guard let room = device.room, !room.isEmpty else { return type }
        return "\(type) in \(room)"
    }

    /// The hardware rows of Details, in the order Manufacturer, Model, Firmware; a part the backend did not report
    /// has no row (never "Unknown").
    static func hardwareRows(of device: Device) -> [DevicePageDetailRow] {
        guard let hardware = device.hardware else { return [] }
        let rows: [(String, String?)] = [
            ("Manufacturer", hardware.manufacturer), ("Model", hardware.model), ("Firmware", hardware.firmware),
        ]
        return rows.compactMap { title, value in value.map { DevicePageDetailRow(title: title, value: $0) } }
    }

    /// "Copy accessory details" for an other accessory (mockup 05): types and names only, never values, to paste
    /// into a request for a standard capability.
    static func accessoryDetails(of device: Device) -> String {
        var lines = ["Accessory: \(device.name)", "Type: \(device.type.rawValue)"]
        for capability in device.capabilities {
            let id = characteristicID(of: capability) ?? capability.stringValue
            let name = device.capabilityNames[capability.stringValue].map { " (\($0))" } ?? ""
            lines.append("Characteristic: \(id)\(name)")
        }
        return lines.joined(separator: "\n")
    }
}

/// One label-value row of Details ("Manufacturer", "Aqara"); VoiceOver reads `accessibilityLabel`.
/// The second line of an unnamed custom capability's row on the device page (D-132).
enum DevicePageUnnamedLine: Hashable, Sendable {
    /// HomeKit names it: "HomeKit's name · not named in Sereno".
    case homeKitName
    /// HomeKit gives no name: the full characteristic UUID, in monospace.
    case identifier(String)

    static let homeKitNameText = "HomeKit\u{2019}s name \u{00B7} not named in Sereno"

    var text: String {
        switch self {
        case .homeKitName: Self.homeKitNameText
        case let .identifier(id): id
        }
    }

    var isMonospaced: Bool {
        if case .identifier = self {
            return true
        }
        return false
    }

    /// The text button that opens the custom capability sheet (D-131, D-132).
    static let nameThis = "Name this\u{2026}"
}

struct DevicePageDetailRow: Identifiable, Hashable, Sendable {
    let title: String
    let value: String

    var id: String {
        title
    }

    var accessibilityLabel: String {
        "\(title), \(value)"
    }
}

// MARK: - Used in Flows

/// One Flow that uses the device: as a trigger (Device Event on this device) or as an action (Device Action whose
/// `device_id` or `device_ids[]` names it). A Device Event on "Any device" is not a use of this device.
struct DeviceFlowUse: Identifiable, Hashable, Sendable {
    let flowID: FlowID
    let name: String
    let enabled: Bool
    /// The capabilities its Device Events start on, in first-seen order.
    var startsOn: [Capability] = []
    /// The capabilities its Device Actions set, in first-seen order.
    var sets: [Capability] = []

    var id: FlowID {
        flowID
    }

    var capabilities: Set<Capability> {
        Set(startsOn + sets)
    }

    /// "sets On / off and Brightness", "starts on Motion · Flow is off" (mockup 05 "Used in Flows").
    func summary(on device: Device) -> String {
        var parts: [String] = []
        if !startsOn.isEmpty {
            parts.append("starts on " + DeviceUsage.list(startsOn.map { DevicePageLayout.name(of: $0, on: device) }))
        }
        if !sets.isEmpty {
            parts.append("sets " + DeviceUsage.list(sets.map { DevicePageLayout.name(of: $0, on: device) }))
        }
        let text = parts.isEmpty ? "uses this device" : parts.joined(separator: ", ")
        return enabled ? text : text + " · Flow is off"
    }
}

enum DeviceUsage {
    /// The Flows that use `device`, by name. Reads the Flows already loaded (`AppModel.currentFlows`); no store query.
    static func uses(of device: DeviceID, in flows: [Flow]) -> [DeviceFlowUse] {
        let raw = device.rawValue
        var uses: [DeviceFlowUse] = []
        for flow in flows {
            var use = DeviceFlowUse(flowID: flow.id, name: flow.name, enabled: flow.enabled)
            // A use whose capability is missing or unreadable still lists the Flow.
            var used = false
            for action in flow.actions {
                let capability = action.config["capability"]?.stringValue.flatMap(Capability.init(string:))
                switch action.type {
                case .deviceEvent:
                    // "any" never equals a device id, so an Any device trigger is not counted.
                    guard action.config["device_id"]?.stringValue == raw else { continue }
                    used = true
                    if let capability, !use.startsOn.contains(capability) {
                        use.startsOn.append(capability)
                    }
                case .deviceAction:
                    guard deviceIDs(in: action.config).contains(raw) else { continue }
                    used = true
                    if let capability, !use.sets.contains(capability) {
                        use.sets.append(capability)
                    }
                default:
                    continue
                }
            }
            if used {
                uses.append(use)
            }
        }
        return uses.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.flowID.description < $1.flowID.description : order == .orderedAscending
        }
    }

    /// How many of `uses` involve `capability`: the row's "Used in" cell.
    static func flowCount(using capability: Capability, in uses: [DeviceFlowUse]) -> Int {
        uses.count { $0.capabilities.contains(capability) }
    }

    /// "1 Flow", "2 Flows"; `nil` for none (the cell reads "—").
    static func usedText(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: "1 Flow"
        default: "\(count) Flows"
        }
    }

    /// `device_id`, or every entry of `device_ids[]` (one id or an array).
    static func deviceIDs(in config: [String: JSONValue]) -> [String] {
        if let id = config["device_id"]?.stringValue {
            return [id]
        }
        switch config["device_ids"] {
        case let .array(values): return values.compactMap(\.stringValue)
        case let .string(id): return [id]
        default: return []
        }
    }

    /// "A", "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

// MARK: - Previous / next

enum DevicePageNavigation {
    /// The table's order as shown: its body, then the "Other accessories" group (D-84), both already searched,
    /// filtered and sorted. The group counts whether it is open or closed: its devices are in the filter.
    static func order(main: [Device], other: [Device]) -> [DeviceID] {
        (main + other).map(\.id)
    }

    /// 1-based position of `id` and the count: "12 of 67". `nil` when the device is not in the current order.
    static func position(of id: DeviceID, in order: [DeviceID]) -> (index: Int, count: Int)? {
        order.firstIndex(of: id).map { ($0 + 1, order.count) }
    }

    /// The device `step` places away from `id` (−1 previous, +1 next); `nil` at either end (no wrap), or when `id`
    /// is no longer in the order.
    static func neighbour(of id: DeviceID, in order: [DeviceID], step: Int) -> DeviceID? {
        guard let index = order.firstIndex(of: id) else { return nil }
        let next = index + step
        return order.indices.contains(next) ? order[next] : nil
    }
}

/// A capability the page scrolls to and briefly highlights (a reading clicked in the table, D-81). `token` makes a
/// second click on the same reading a new request.
struct DevicePageFocus: Hashable, Sendable {
    let capability: Capability
    let token: Int
}

// MARK: - Per-capability menu

/// What the row menu's two device-event-log items depend on (D-85): whether the log is on, whether this capability
/// is left out of it (on every device, ADR 0030 §4), and whether the log holds rows of it on this device.
struct DeviceLogMenuState: Hashable, Sendable {
    var logEnabled = false
    var isExcluded = false
    var hasHistory = false
}

/// The menu at the end of each capability row (D-85), in mockup order. Items that do not apply are hidden, never
/// shown disabled.
enum DeviceCapabilityMenuItem: CaseIterable, Hashable, Sendable {
    case createFlow
    case viewHistory
    case leaveOutOfLog
    /// "Edit custom capability…" on a row an alias stands behind (D-132).
    case editCustom
    case copyID

    /// Whether the item applies: "View history in Data" while the log is on or holds rows of the capability on this
    /// device; the log item while the log is on. ``editCustom`` also needs the row's alias (``shown(in:for:on:)``).
    func isAvailable(in log: DeviceLogMenuState) -> Bool {
        switch self {
        case .createFlow, .copyID: true
        case .viewHistory: log.logEnabled || log.hasHistory
        case .leaveOutOfLog: log.logEnabled
        case .editCustom: false
        }
    }

    /// Whether a separator precedes the item (mockup 05: between the history and log items; D-132: before the
    /// custom capability item).
    var startsGroup: Bool {
        self == .leaveOutOfLog || self == .editCustom
    }

    /// The item's title. The log item asks first (the exclusion applies to every device), so it ends in "…"; once
    /// the capability is left out it reads "Record <Capability> in the device event log" and applies at once.
    func title(
        for capability: Capability, on device: Device, log: DeviceLogMenuState = DeviceLogMenuState()
    ) -> String {
        let name = DevicePageLayout.name(of: capability, on: device)
        return switch self {
        case .createFlow: "Create Flow when \(name) changes…"
        case .viewHistory: "View history in Data"
        case .leaveOutOfLog:
            log.isExcluded ? "Record \(name) in the device event log" : "Leave out of the device event log…"
        case .editCustom: "Edit custom capability\u{2026}"
        case .copyID: capability.isVendor ? "Copy characteristic ID" : "Copy slug"
        }
    }

    /// The row menu of `capability` on `device`: the log's items, and "Edit custom capability…" when an alias stands
    /// behind the row (a named custom or a treated standard capability, D-132).
    static func shown(
        in log: DeviceLogMenuState, for capability: Capability, on device: Device
    ) -> [DeviceCapabilityMenuItem] {
        let custom = DeviceLabels.isCustom(capability, on: device)
        return allCases.filter { $0 == .editCustom ? custom : $0.isAvailable(in: log) }
    }

    /// What "Copy slug" / "Copy characteristic ID" copies: `brightness`, or the id inside `custom(…)`.
    static func copyText(for capability: Capability) -> String {
        DevicePageLayout.characteristicID(of: capability) ?? capability.stringValue
    }

    /// The items the menu shows: the available ones, in order.
    static func shown(in log: DeviceLogMenuState) -> [DeviceCapabilityMenuItem] {
        allCases.filter { $0.isAvailable(in: log) }
    }
}

/// The confirmation "Leave out of the device event log…" opens (D-85): the setting is global, so it says so.
enum DeviceLogExclusionWording {
    static func title(_ name: String) -> String {
        "Leave \(name) out of the device event log?"
    }

    static func message(_ name: String, device: String) -> String {
        "This applies to \(name) on every device, not only \(device). Sereno stops recording its changes at once. "
            + "History already recorded stays until retention removes it. You can record it again from this menu "
            + "or in Settings › Advanced."
    }

    static let confirm = "Leave out"
}
