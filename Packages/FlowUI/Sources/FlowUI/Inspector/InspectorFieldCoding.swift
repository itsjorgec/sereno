// InspectorFieldCoding — how a schema row reads and writes the raw config (ADR 0027 §5: the form edits the raw
// `[String: JSONValue]` and the engine judges it). UIKit-free.

import DeviceKit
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
        case .plain, .deviceActionMode: return FieldValueCoding.string(from: value)
        case .typedLiteral: return literalText(value)
        case .deviceCondition: return DeviceConditionForm(config: config).selected.id
        case .numberPair: return pairText(stored(field, in: config))
        }
    }

    /// The devices of a device field: `device_id`, or every `device_ids[]` entry.
    public static func deviceIDs(in config: [String: JSONValue]) -> [String] {
        if let single = config["device_id"]?.stringValue, !single.isEmpty {
            return [single]
        }
        return FieldValueCoding.deviceIDs(from: config["device_ids"])
    }

    /// The one device a step names, `nil` for none, several or "Any device".
    public static func singleDevice(in config: [String: JSONValue], devices: [Device]) -> Device? {
        let ids = deviceIDs(in: config)
        guard ids.count == 1, ids[0] != DeviceEventConfig.anyDevice else { return nil }
        return devices.first { $0.id.rawValue == ids[0] }
    }

    // MARK: - Legacy capabilities (ADR 0034 §7)

    /// The capability a stored legacy `custom(<UUID>)` names on the step's devices, `nil` when there is nothing to
    /// resolve: every chosen device must resolve it (``Device/resolvedCapability(_:)``) to the same standard
    /// capability it reports, so a heater-cooler's old Active reads as Power while a Television, which still
    /// reports Active as `custom`, keeps it. "Any device" resolves only a characteristic that moved on every type,
    /// as the trigger does. While a chosen device is not in `devices` (the Home has not loaded) nothing resolves.
    public static func resolvedLegacyCapability(in config: [String: JSONValue], devices: [Device]) -> String? {
        guard let raw = config["capability"]?.stringValue, let stored = Capability(string: raw),
              case .custom = stored else { return nil }
        let ids = deviceIDs(in: config)
        if AnyDeviceChoice.isAny(ids) {
            return Capability.resolvingLegacy(stored, on: nil)?.stringValue
        }
        let chosen = devices.filter { ids.contains($0.id.rawValue) }
        guard !ids.isEmpty, chosen.count == Set(ids).count else { return nil }
        let resolved = Set(chosen.map { $0.resolvedCapability(stored) })
        guard resolved.count == 1, let only = resolved.first.flatMap(\.self), only != stored else { return nil }
        return only.stringValue
    }

    /// `config` as the form shows it: a legacy `custom(<UUID>)` capability replaced by what it became on the
    /// step's devices (``resolvedLegacyCapability(in:devices:)``), so the row, its list and "Set to" read the
    /// capability the Flow runs with.
    public static func resolvingLegacyCapability(
        in config: [String: JSONValue], devices: [Device]
    ) -> [String: JSONValue] {
        guard let resolved = resolvedLegacyCapability(in: config, devices: devices) else { return config }
        var shown = config
        shown["capability"] = .string(resolved)
        return shown
    }

    /// `edits` to the stored `config`, plus the resolved capability when the stored one is a legacy slug the edits
    /// leave alone: an edit to any row of the step stores the capability the form showed.
    public static func storingResolvedCapability(
        _ edits: [String: JSONValue?], in config: [String: JSONValue], devices: [Device]
    ) -> [String: JSONValue?] {
        guard edits["capability"] == nil, !edits.isEmpty,
              let resolved = resolvedLegacyCapability(in: config, devices: devices) else { return edits }
        var result = edits
        result["capability"] = .some(.string(resolved))
        return result
    }

    // MARK: - "Fires when" (D-92)

    /// The sentence under the "Fires when" group with the device's real name and, for one reachable device,
    /// where its reading is now ("It is below that now"); "any device" for Any device, "the device" while the
    /// device is not loaded.
    public static func conditionSummary(config: [String: JSONValue], device: Device?) -> String? {
        let form = DeviceConditionForm(config: config, capabilityNames: device?.capabilityNames ?? [:])
        let subject: DeviceConditionForm.Subject = if config["device_id"]?.stringValue == DeviceEventConfig.anyDevice {
            .anyDevice
        } else {
            device.map { .device($0.name) } ?? .unnamed
        }
        return form.summary(subject: subject, now: CapabilityValueModel.liveValue(of: form.capability, on: device))
    }

    /// Whether the two number fields can show `value` whole: nothing yet, or a pair of numbers or empty sides.
    /// Anything else (a template, typed text) keeps the text field, so nothing stored is hidden.
    public static func isNumberPair(_ value: JSONValue?) -> Bool {
        guard let value else { return true }
        guard let pair = value.arrayValue, pair.count == 2 else { return false }
        return pair.allSatisfy { $0.isNull || $0.doubleValue != nil }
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
        case .plain, .deviceActionMode: return [field.key: .string(text)]
        case .typedLiteral: return [field.key: typedValue(text)]
        case .deviceCondition: return field.optionEdits[text] ?? [field.key: .string(text)]
        case .numberPair: return [field.key: pairValue(text)]
        }
    }

    // MARK: - Number pairs ("is between")

    /// `[40, 60]` as "40 to 60"; a template or anything else as its literal text, so nothing stored is hidden.
    public static func pairText(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        if let pair = value.arrayValue, pair.count == 2, let low = pair[0].doubleValue, let high = pair[1].doubleValue {
            return FieldValueCoding.numberText(low) + pairSeparator + FieldValueCoding.numberText(high)
        }
        if let text = value.stringValue {
            return text
        }
        return literalText(value)
    }

    /// "40 to 60" (or `[40, 60]`) as `[40, 60]`; a template, or text that is not yet two whole numbers ("40 to",
    /// "40 to 60."), is kept as typed so the field never rewrites what is being typed (the engine reports it).
    public static func pairValue(_ text: String) -> JSONValue {
        if Template.containsExpression(text) {
            return .string(text)
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), case let .array(items) = typedValue(trimmed), items.count == 2,
           items.allSatisfy({ $0.doubleValue != nil })
        {
            return .array(items)
        }
        let parts = trimmed.components(separatedBy: pairSeparator)
        guard parts.count == 2 else { return .string(text) }
        let numbers = parts.compactMap { part -> Double? in
            guard case let .value(number) = FieldValueCoding.parseNumber(part),
                  FieldValueCoding.numberText(number) == part
            else { return nil }
            return number
        }
        return numbers.count == 2 ? .array(numbers.map(JSONValue.number)) : .string(text)
    }

    static let pairSeparator = " to "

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

/// The engine's `invalid_config` messages as sentences under a row (D-47 "empty/invalid messages read as
/// sentences"): "Request URL is required.", "Expected an http or https URL, got \"x\".", "Rule 2 right side is
/// required.". UIKit-free.
public enum InspectorFieldMessages {
    /// Message openings that read as a predicate of the field ("is required.", "must not be empty.").
    static let predicates = ["is ", "must ", "may ", "should "]

    /// `message` as a sentence about `subject`: a predicate is prefixed with the subject; anything else (a
    /// lower-case "expected …", a full engine sentence) is capitalised and kept.
    public static func sentence(subject: String, message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first else { return subject + " is not valid." }
        if predicates.contains(where: trimmed.hasPrefix) {
            return subject + " " + trimmed
        }
        let text = first.isUppercase ? trimmed : first.uppercased() + trimmed.dropFirst()
        return text.hasSuffix(".") ? text : text + "."
    }

    /// The subject of an issue on `path` in `field`'s row: the row label for the key itself, "Rule 2 right side"
    /// for a rule side, "Header “X-Key”" for an object member, "Key fields, item 2" for a list entry.
    public static func subject(of path: String, in field: FieldSchema) -> String {
        guard path != field.key, path.hasPrefix(field.key) else {
            return path == field.key ? field.label : path
        }
        let rest = String(path.dropFirst(field.key.count))
        if let member = memberName(rest) {
            return memberNoun(field.key) + " \u{201C}" + member + "\u{201D}"
        }
        guard let index = leadingIndex(rest) else { return path }
        let tail = rest.drop { $0 != "]" }.dropFirst()
        if field.key == "rules" {
            let sides = [".left": "left side", ".right": "right side", ".operator": "operator"]
            return "Rule \(index + 1)" + (sides[String(tail)].map { " " + $0 } ?? "")
        }
        return field.label + ", item \(index + 1)"
    }

    /// The row message for an issue on `path`, with the trigger's value messages in product words (D-92).
    public static func text(path: String, message: String, field: FieldSchema) -> String {
        if path == field.key, let product = conditionValueMessage(message, field: field) {
            return product
        }
        return sentence(subject: subject(of: path, in: field), message: message)
    }

    /// The Device Event value messages (`DeviceEventConfig.readValue`) as the form's words: "Enter two numbers,
    /// low then high, such as 40 to 60." instead of "expected a [low, high] pair of numbers for \"between\"".
    static func conditionValueMessage(_ message: String, field: FieldSchema) -> String? {
        if message.contains("[low, high] pair") {
            return "Enter two numbers, low then high, such as 40 to 60."
        }
        if message.hasPrefix("the low bound must not exceed the high bound") {
            return "The first number must not be more than the second."
        }
        if message.hasPrefix("expected a number for \"") {
            return field.label + " must be a number."
        }
        return nil
    }

    /// `["X-Key"]` → `X-Key`.
    private static func memberName(_ rest: String) -> String? {
        guard rest.hasPrefix("[\""), rest.hasSuffix("\"]") else { return nil }
        return String(rest.dropFirst(2).dropLast(2))
    }

    /// `[3].left` → 3.
    private static func leadingIndex(_ rest: String) -> Int? {
        guard rest.hasPrefix("["), let close = rest.firstIndex(of: "]") else { return nil }
        return Int(rest[rest.index(after: rest.startIndex) ..< close])
    }

    private static func memberNoun(_ key: String) -> String {
        switch key {
        case "headers": "Header"
        case "query": "Query parameter"
        default: "Field"
        }
    }
}
