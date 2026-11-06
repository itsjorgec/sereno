// CanvasSubtitles — the one-line node summary and the footer line (DESIGN §3, D-06), ported from the
// `summary` functions of `mockups/shared/sample-flow.js`.
//
// UIKit-free so `swift test` covers every type. A node that names a device reads like a sentence (D-93, PRD
// §11.2): the device's name from `CanvasDeviceNames`, the capability's name and the value formatted the way the
// Devices section formats it ("Dining Lights · Brightness → 40%"). A raw device identifier is never shown.
// Flow slugs are still shown as stored (the inspector resolves names).

import DeviceKit
import FlowEngine
import FlowFormat
import Foundation

/// Per-type one-line summaries of an action's config (DESIGN §3: "derived from config per type; not
/// user-editable"). Missing fields are skipped rather than printed as "undefined", and a config that yields
/// nothing falls back to the type label. `devices` resolves device ids to names (D-93); without it, device
/// nodes show the capability part only.
public enum CanvasSubtitles {
    // swiftlint:disable:next cyclomatic_complexity
    public static func summary(for action: Action, devices: CanvasDeviceNames = .notLoaded) -> String {
        let config = action.config
        let text = switch action.type {
        case .deviceEvent: deviceEvent(config, devices)
        case .schedule: schedule(config)
        case .webhook: webhook(config)
        case .httpRequest: httpRequest(config)
        case .deviceAction: deviceAction(config, devices)
        case .condition: condition(config)
        case .transform: transform(config)
        case .delay: delay(config)
        case .store: store(config)
        case .notify: notify(config)
        case .sendToFlow: sendToFlow(config)
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? action.type.label : trimmed
    }

    /// The footer line (DESIGN §3, §9; D-06): the run's error message first, then the note, then
    /// "Flow return", joined with " · " as the mockup does. `nil` when there is nothing to show.
    public static func footer(notes: String, isReturn: Bool, errorMessage: String? = nil) -> String? {
        var parts: [String] = []
        if let errorMessage, !errorMessage.isEmpty {
            parts.append(errorMessage)
        }
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            parts.append(note.replacingOccurrences(of: "\n", with: " "))
        }
        if isReturn {
            parts.append(returnFooter)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// D-06: the Flow-return marker.
    public static let returnFooter = "Flow return"

    /// D-93: what stands in the device's place when there is no usable device.
    public static let chooseDevice = UnmappedRef.summary
    public static let missingDevice = "Missing device"

    /// About how many characters fit the subtitle line (206 pt of 11 pt text, DESIGN §3). Past it the device
    /// name is shortened in the middle so the capability and value stay whole (D-93); the layer still cuts
    /// at the end whatever is left over (a long template).
    static let lineBudget = 40
    /// The device name never shortens below this many characters.
    static let minimumNameLength = 12

    // MARK: Per type (sample-flow.js `ACTION_TYPES[*].summary`)

    /// `<device> · <Capability>[ <condition words> <value>]` (D-93): `changed` is the capability alone ("Any
    /// device · Leak"), the others read as in the trigger form's choices ("Humidity rises above 60%").
    static func deviceEvent(_ config: [String: JSONValue], _ devices: CanvasDeviceNames) -> String {
        let device = devicePart(config, devices)
        let capability = string(config["capability"])
        let condition = string(config["condition"]) ?? DeviceEventConfig.Condition.changed.rawValue
        let name = capability.map { capabilityName($0, device.entry) }
        var tail = name ?? ""
        if condition != DeviceEventConfig.Condition.changed.rawValue {
            let value = config["value"].flatMap { $0.isNull ? nil : $0 }
            let words = conditionWords(condition, value: value, capability: capability, name: name)
            tail = [name, words].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " ")
        }
        return line(device, tail)
    }

    /// Solar modes: `sunset -15m`; otherwise `<mode> · <expression>`.
    static func schedule(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "daily_at"
        if mode == "sunrise" || mode == "sunset" {
            guard let offset = config["offset_minutes"]?.doubleValue, offset != 0 else { return mode }
            return "\(mode) \(offset > 0 ? "+" : "")\(number(offset))m"
        }
        return join(mode, string(config["expression"]))
    }

    /// `POST/GET /hooks/<path>`.
    static func webhook(_ config: [String: JSONValue]) -> String {
        let methods = config["methods"]?.arrayValue?.compactMap(\.stringValue).filter { !$0.isEmpty } ?? []
        let path = string(config["path"]) ?? ""
        return "\((methods.isEmpty ? ["POST"] : methods).joined(separator: "/")) /hooks/\(path)"
    }

    /// `<METHOD> <host/path>`.
    static func httpRequest(_ config: [String: JSONValue]) -> String {
        let method = string(config["method"]) ?? "GET"
        guard let url = string(config["url"]) else { return method }
        return "\(method) \(shortURL(url))"
    }

    /// `<device> · <Capability> → <value>` (D-93): "Dining Lights · Brightness → 40%".
    static func deviceAction(_ config: [String: JSONValue], _ devices: CanvasDeviceNames) -> String {
        let device = devicePart(config, devices)
        let capability = string(config["capability"])
        var tail = capability.map { capabilityName($0, device.entry) } ?? ""
        var cuttable = 0
        if let value = config["value"], !value.isNull {
            let text = valueText(value, capability: capability)
            tail += (tail.isEmpty ? "" : " ") + "→ " + text
            // A template is the one part the layer may cut at the end (D-93), so it does not shorten the name.
            cuttable = value.stringValue.map(isTemplate) == true ? text.count : 0
        }
        return line(device, tail, cuttable: cuttable)
    }

    /// `N rule(s) · <match>`.
    static func condition(_ config: [String: JSONValue]) -> String {
        let count = config["rules"]?.arrayValue?.count ?? 0
        return "\(count) rule\(count == 1 ? "" : "s") · \(string(config["match"]) ?? "all")"
    }

    /// `<mode>[ · N fields]` (the field count for `build` templates that are objects).
    static func transform(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "build"
        guard mode == "build", let fields = config["template"]?.objectValue else { return mode }
        return "\(mode) · \(fields.count) field\(fields.count == 1 ? "" : "s")"
    }

    /// `until <time>` or the duration (a bare number is seconds, shown as `30s`).
    static func delay(_ config: [String: JSONValue]) -> String {
        if let until = string(config["until"]) {
            return "until \(until)"
        }
        if let seconds = config["duration"]?.doubleValue {
            return "\(number(seconds))s"
        }
        return string(config["duration"]) ?? ""
    }

    /// `<mode> → <table>`.
    static func store(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) ?? "insert"
        guard let table = string(config["table"]) else { return mode }
        return "\(mode) → \(table)"
    }

    /// `<channel> · “<title>”`.
    static func notify(_ config: [String: JSONValue]) -> String {
        let channel = string(config["channel"]) ?? "macos"
        guard let title = string(config["title"]) else { return channel }
        return "\(channel) · “\(title)”"
    }

    /// `<flow> · wait` or `<flow> · fire & forget`.
    static func sendToFlow(_ config: [String: JSONValue]) -> String {
        let mode = string(config["mode"]) == "fire_and_forget" ? "fire & forget" : "wait"
        return join(string(config["target_flow"]) ?? "No Flow", mode)
    }

    // MARK: Helpers

    /// What a device node shows in the device's place (D-93).
    struct DevicePart {
        enum Kind: Equatable {
            /// The device's name (shortened first when the line is long).
            case name
            /// "Any device", "3 devices", "Choose a device", "Missing device" or a template: kept whole.
            case fixed
            /// The device list has not arrived: nothing, so the identifier never flashes.
            case hidden
        }

        var kind: Kind
        var text: String
        var entry: CanvasDeviceNames.Entry?
    }

    static func devicePart(_ config: [String: JSONValue], _ devices: CanvasDeviceNames) -> DevicePart {
        let ids: [String] = if let id = string(config["device_id"]) {
            [id]
        } else {
            config["device_ids"]?.arrayValue?.compactMap { string($0) } ?? []
        }
        switch ids.count {
        case 0: return DevicePart(kind: .fixed, text: chooseDevice)
        case 1: break
        default: return DevicePart(kind: .fixed, text: "\(ids.count) devices")
        }
        let id = ids[0]
        if id == DeviceEventConfig.anyDevice {
            return DevicePart(kind: .fixed, text: AnyDeviceChoice.title)
        }
        if id.hasPrefix(DeviceReference.prefix) {
            return DevicePart(kind: .fixed, text: chooseDevice)
        }
        if isTemplate(id) {
            return DevicePart(kind: .fixed, text: id)
        }
        if let entry = devices.entry(id) {
            return DevicePart(kind: .name, text: entry.label, entry: entry)
        }
        return devices.isLoaded ? DevicePart(kind: .fixed, text: missingDevice) : DevicePart(kind: .hidden, text: "")
    }

    /// The device part and the tail joined with " · "; a long device name is shortened in the middle (D-93).
    /// The last `cuttable` characters of `tail` (a template) do not count against the line.
    static func line(_ device: DevicePart, _ tail: String, cuttable: Int = 0) -> String {
        switch device.kind {
        case .hidden:
            return tail
        case .fixed:
            return join(device.text, tail)
        case .name:
            guard !tail.isEmpty else { return device.text }
            let room = lineBudget - (tail.count - cuttable) - 3
            let limit = max(minimumNameLength, room)
            return join(MiddleElision.text(device.text, limit: limit), tail)
        }
    }

    /// The capability's name on the device when known (HomeKit's own name for an Other one, D-71), else its
    /// standard name, else the stored text.
    static func capabilityName(_ stored: String, _ entry: CanvasDeviceNames.Entry?) -> String {
        guard let capability = Capability(string: stored) else { return stored }
        return capability.displayName(in: entry?.capabilityNames ?? [:])
    }

    /// A value as the Devices section writes it (`DeviceValueFormatter`, D-44); a template as written.
    static func valueText(_ value: JSONValue, capability: String?) -> String {
        if let text = value.stringValue, isTemplate(text) {
            return text
        }
        guard let capability = capability.flatMap(Capability.init(string:)) else { return format(value) }
        return DeviceValueFormatter.format(value, for: capability)
    }

    /// The trigger's condition in words (the mockup's "Fires when" choices, from `DeviceConditionWording`, the one
    /// source the inspector shares). An `equals` whose value reads as the capability's own name ("Motion" on
    /// Motion) is just the name.
    static func conditionWords(_ condition: String, value: JSONValue?, capability: String?, name: String?) -> String? {
        let text = value.map { valueText($0, capability: capability) }
        let words: String
        switch DeviceEventConfig.Condition(rawValue: condition) {
        case .changed: return nil
        case .equals:
            if let text, text == name {
                return nil
            }
            words = DeviceConditionWording.phrase(.equals)
        case .between:
            if let pair = value?.arrayValue, pair.count == 2 {
                return DeviceConditionWording.between(
                    valueText(pair[0], capability: capability), valueText(pair[1], capability: capability)
                )
            }
            words = DeviceConditionWording.phrase(.between)
        case let known?: words = DeviceConditionWording.phrase(known)
        case nil: words = condition
        }
        return [words, text].compactMap(\.self).joined(separator: " ")
    }

    private static func isTemplate(_ text: String) -> Bool {
        text.contains("{{")
    }

    private static func string(_ value: JSONValue?) -> String? {
        guard let text = value?.stringValue?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        return text
    }

    private static func join(_ parts: String?...) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// sample-flow.js `fmt`: strings as-is, everything else as JSON.
    static func format(_ value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case let .bool(flag): flag ? "true" : "false"
        case let .number(number): self.number(number)
        case let .string(text): text
        case let .array(items): "[" + items.map(json).joined(separator: ",") + "]"
        case let .object(fields):
            "{" + fields.keys.sorted().map { "\"\($0)\":" + json(fields[$0] ?? .null) }.joined(separator: ",") + "}"
        }
    }

    private static func json(_ value: JSONValue) -> String {
        if case let .string(text) = value {
            return "\"\(text)\""
        }
        return format(value)
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }

    /// sample-flow.js `shortUrl`: host plus path for absolute URLs; anything else (templates) raw.
    static func shortURL(_ raw: String) -> String {
        guard let components = URLComponents(string: raw), let host = components.host, !host.isEmpty else {
            return raw
        }
        let path = components.path
        return path.count > 1 ? host + path : host
    }
}
