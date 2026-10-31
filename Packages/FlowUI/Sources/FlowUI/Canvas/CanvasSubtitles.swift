// CanvasSubtitles — the one-line node summary and the footer line (DESIGN §3, D-06), ported from the
// `summary` functions of `mockups/shared/sample-flow.js`.
//
// UIKit-free so `swift test` covers every type. The canvas has no device list, so device ids are shown
// raw; Flow slugs likewise (the inspector resolves names). A Device Event on `device_id: "any"` reads
// "Any device · <Capability>" so its reach is visible on the canvas (ADR 0032 §2).

import DeviceKit
import FlowEngine
import Foundation

/// Per-type one-line summaries of an action's config (DESIGN §3: "derived from config per type; not
/// user-editable"). Missing fields are skipped rather than printed as "undefined", and a config that yields
/// nothing falls back to the type label.
public enum CanvasSubtitles {
    // swiftlint:disable:next cyclomatic_complexity
    public static func summary(for action: Action) -> String {
        let config = action.config
        let text = switch action.type {
        case .deviceEvent: deviceEvent(config)
        case .schedule: schedule(config)
        case .webhook: webhook(config)
        case .httpRequest: httpRequest(config)
        case .deviceAction: deviceAction(config)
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

    // MARK: Per type (sample-flow.js `ACTION_TYPES[*].summary`)

    /// `<device> · <capability> <condition>[ <value>]`; the value only when the condition is not `changed`.
    /// `device_id: "any"` reads `Any device · <Capability name>[ <condition> <value>]` (ADR 0032 §2).
    static func deviceEvent(_ config: [String: JSONValue]) -> String {
        let condition = string(config["condition"]) ?? "changed"
        if string(config["device_id"]) == DeviceEventConfig.anyDevice {
            let capability = string(config["capability"]).map { Capability(string: $0)?.displayName ?? $0 }
            var tail = [capability, condition == "changed" ? nil : condition].compactMap(\.self).joined(separator: " ")
            if condition != "changed", let value = config["value"], !value.isNull {
                tail += " " + format(value)
            }
            return join(AnyDeviceChoice.title, tail)
        }
        var tail = [string(config["capability"]), condition].compactMap(\.self).joined(separator: " ")
        if condition != "changed", let value = config["value"], !value.isNull {
            tail += " " + format(value)
        }
        return join(device(config), tail)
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

    /// `<device> · <capability> → <value>`.
    static func deviceAction(_ config: [String: JSONValue]) -> String {
        var tail = string(config["capability"]) ?? ""
        if let value = config["value"], !value.isNull {
            tail += (tail.isEmpty ? "" : " ") + "→ " + format(value)
        }
        return join(device(config), tail)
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

    private static func device(_ config: [String: JSONValue]) -> String {
        if let id = string(config["device_id"]) {
            return id
        }
        let ids = config["device_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
        switch ids.count {
        case 0: return "No device"
        case 1: return ids[0]
        default: return "\(ids.count) devices"
        }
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
