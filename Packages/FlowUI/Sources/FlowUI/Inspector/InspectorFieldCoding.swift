// InspectorFieldCoding — how a schema row reads and writes the raw config (ADR 0027 §5: the form edits the raw
// `[String: JSONValue]` and the engine judges it). UIKit-free.

import FlowEngine
import Foundation

/// Reads and writes one ``FieldSchema`` against an action's raw config.
public enum InspectorFieldCoding {
    // MARK: - Reading

    /// The stored value of `field`, `nil` when absent or JSON `null`.
    public static func stored(_ field: FieldSchema, in config: [String: JSONValue]) -> JSONValue? {
        guard let value = config[field.key], !value.isNull else { return nil }
        return value
    }

    /// The stored value, else the field's default.
    public static func effective(_ field: FieldSchema, in config: [String: JSONValue]) -> JSONValue? {
        stored(field, in: config) ?? field.defaultValue
    }

    /// The text a text/template/select/capability/flow/credential control shows.
    public static func text(_ field: FieldSchema, in config: [String: JSONValue]) -> String {
        let value = effective(field, in: config)
        switch field.coding {
        case .plain: return FieldValueCoding.string(from: value)
        case .typedLiteral: return literalText(value)
        }
    }

    /// The devices of a device field: `device_id`, or every `device_ids[]` entry.
    public static func deviceIDs(in config: [String: JSONValue]) -> [String] {
        if let single = config["device_id"]?.stringValue, !single.isEmpty {
            return [single]
        }
        return FieldValueCoding.deviceIDs(from: config["device_ids"])
    }

    // MARK: - Writing

    /// An edit that removes its key (spelled out because `JSONValue` is `ExpressibleByNilLiteral`, so a bare
    /// `nil` can mean JSON `null`).
    public static let removal: JSONValue? = .none

    /// The config edits for text typed into `field`: blank removes the key (the engine reads absent and `null`
    /// alike), anything else is stored per the field's coding.
    public static func edits(forText text: String, field: FieldSchema) -> [String: JSONValue?] {
        guard !text.isEmpty else { return [field.key: removal] }
        switch field.coding {
        case .plain: return [field.key: .string(text)]
        case .typedLiteral: return [field.key: typedValue(text)]
        }
    }

    /// The config edits for a device selection: one device is `device_id`, several are `device_ids[]` (only when
    /// the field allows it), none removes both (PRD §7.2 A2 "device_id (or device_ids[])").
    public static func edits(forDevices ids: [String], field: FieldSchema) -> [String: JSONValue?] {
        let multiple = field.allowsMultiple && ids.count > 1
        var edits: [String: JSONValue?] = [:]
        edits["device_id"] = .some(multiple || ids.isEmpty ? removal : .string(ids[0]))
        if field.allowsMultiple {
            edits["device_ids"] = .some(multiple ? FieldValueCoding.json(fromStrings: ids) : removal)
        }
        return edits
    }

    /// Applies `edits` to `config` (`nil` removes the key).
    public static func apply(_ edits: [String: JSONValue?], to config: inout [String: JSONValue]) {
        for (key, value) in edits {
            if let value {
                config[key] = value
            } else {
                config.removeValue(forKey: key)
            }
        }
    }

    // MARK: - Typed literals (D-17)

    /// The stored value for literal text: a template stays a string; `[ … ]` / `{ … }` that parses as JSON is that
    /// JSON; otherwise the D-17 typing (`72` → number, `true` → bool, `null`, quoted text → string).
    public static func typedValue(_ text: String) -> JSONValue {
        if Template.containsExpression(text) {
            return .string(text)
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = trimmed.first, first == "[" || first == "{", let data = trimmed.data(using: .utf8),
           let parsed = try? JSONDecoder().decode(JSONValue.self, from: data)
        {
            return parsed
        }
        return ConditionConfig.RuleSide.typedLiteral(text)
    }

    /// The text that ``typedValue(_:)`` maps back to `value`: numbers and booleans bare, arrays and objects as
    /// compact JSON, a string verbatim unless it would read back as another type (then quoted).
    public static func literalText(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        switch value {
        case .null: return "null"
        case let .bool(flag): return flag ? "true" : "false"
        case let .number(number): return FieldValueCoding.numberText(number)
        case let .string(text):
            return typedValue(text) == value ? text : "\"" + text + "\""
        case .array, .object:
            return compactJSON(value)
        }
    }

    /// One-line JSON with `, ` and `: ` separators and sorted keys (`[10, 20]`).
    static func compactJSON(_ value: JSONValue) -> String {
        switch value {
        case let .array(elements):
            return "[" + elements.map(compactJSON).joined(separator: ", ") + "]"
        case let .object(members):
            let pairs = members.keys.sorted().map { key in
                JSONValue.string(key).description + ": " + compactJSON(members[key] ?? .null)
            }
            return "{" + pairs.joined(separator: ", ") + "}"
        case .string:
            return value.description
        case .null, .bool, .number:
            return value == .null ? "null" : literalText(value)
        }
    }

    // MARK: - Field paths

    /// The top-level config key of a `FlowIssue.field` / `ConfigIssue.field` path: `rules[0].left` → `rules`,
    /// `headers["X"]` → `headers`, `url` → `url`.
    public static func topLevelKey(of path: String) -> String {
        let end = path.firstIndex { $0 == "." || $0 == "[" } ?? path.endIndex
        return String(path[..<end])
    }
}
