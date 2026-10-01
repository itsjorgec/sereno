// FieldValueCoding — conversions between a config `JSONValue` and the binding type each field control edits
// (DESIGN §8). UIKit-free; every pair round-trips (see FieldValueCodingTests).

import FlowEngine
import Foundation

/// Converters between `JSONValue` and control binding types.
public enum FieldValueCoding {
    // MARK: String

    /// The text a string control shows for `value`: strings verbatim, numbers and booleans in their JSON
    /// spelling, everything else (`null`, arrays, objects, absent) as "".
    public static func string(from value: JSONValue?) -> String {
        switch value {
        case let .string(text): text
        case let .number(number): numberText(number)
        case let .bool(flag): flag ? "true" : "false"
        case .null, .array, .object, nil: ""
        }
    }

    /// The config value for a string control's text.
    public static func json(fromString text: String) -> JSONValue {
        .string(text)
    }

    // MARK: Number

    /// Result of parsing a numeric field's text.
    public enum NumberParse: Sendable, Equatable {
        case empty
        case value(Double)
        case invalid
    }

    /// Parses `text` as a finite number; blank is `.empty`.
    public static func parseNumber(_ text: String) -> NumberParse {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .empty
        }
        guard let number = Double(trimmed), number.isFinite else { return .invalid }
        return .value(number)
    }

    /// The number a numeric control shows for `value`, or `nil` when it is not a number.
    public static func number(from value: JSONValue?) -> Double? {
        value?.doubleValue
    }

    /// The config value for a numeric control: `null` when empty.
    public static func json(fromNumber number: Double?) -> JSONValue {
        number.map(JSONValue.number) ?? .null
    }

    /// `60` → "60", `2.5` → "2.5" (no trailing ".0").
    public static func numberText(_ number: Double) -> String {
        if number.isFinite, number == number.rounded(), abs(number) < 1e15 {
            return String(Int64(number))
        }
        return String(number)
    }

    // MARK: Bool

    /// The flag a switch shows for `value` (`false` unless it is `true`).
    public static func bool(from value: JSONValue?) -> Bool {
        value?.boolValue ?? false
    }

    public static func json(fromBool flag: Bool) -> JSONValue {
        .bool(flag)
    }

    // MARK: Strings

    /// The chips a list control shows: the string elements of an array, or the single string of a string
    /// value; other shapes yield none.
    public static func strings(from value: JSONValue?) -> [String] {
        switch value {
        case let .array(elements): elements.compactMap(\.stringValue)
        case let .string(text): text.isEmpty ? [] : [text]
        default: []
        }
    }

    public static func json(fromStrings strings: [String]) -> JSONValue {
        .array(strings.map(JSONValue.string))
    }

    // MARK: Duration

    /// The text a duration control shows: strings verbatim, numbers as bare seconds.
    public static func durationText(from value: JSONValue?) -> String {
        string(from: value)
    }

    /// The config value for duration text: blank → `null`, bare seconds → a number, a `{{ … }}` template → the
    /// string as typed, `30s`/`5m`/… → the trimmed
    /// string (the engine normalises at run time).
    public static func json(fromDurationText text: String) -> JSONValue {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .null
        }
        if DurationInput.isTemplate(trimmed) {
            return .string(trimmed)
        }
        if case let .value(number) = parseNumber(trimmed) {
            return .number(number)
        }
        return .string(trimmed)
    }

    // MARK: Device ids

    /// `device_ids` accepts one id or an array; both read as a list.
    public static func deviceIDs(from value: JSONValue?) -> [String] {
        strings(from: value)
    }
}

/// Normalisation and validation of duration text for `DurationControl` (DESIGN §8 "duration").
public enum DurationInput {
    public struct Result: Sendable, Equatable {
        /// The canonical form (`90` → "1m30s"), `nil` when the text is blank or invalid.
        public var normalized: String?
        /// The inline error, `nil` when the text is blank or valid.
        public var error: String?
        public var seconds: Double?
        /// `true` for a `{{ … }}` template, which resolves at run time and so is valid as typed.
        public var isTemplate = false
    }

    /// Whether `text` is a template (`{{ … }}`) rather than a duration literal; the Delay action accepts either.
    public static func isTemplate(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("{{") && trimmed.contains("}}")
    }

    /// Evaluates `text` with the engine's `DurationLiteral` grammar.
    public static func evaluate(_ text: String) -> Result {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Result(normalized: nil, error: nil, seconds: nil) }
        if isTemplate(trimmed) {
            return Result(normalized: nil, error: nil, seconds: nil, isTemplate: true)
        }
        do {
            let literal = try DurationLiteral(trimmed)
            return Result(normalized: normalize(seconds: literal.seconds), error: nil, seconds: literal.seconds)
        } catch {
            return Result(normalized: nil, error: error.message, seconds: nil)
        }
    }

    /// Canonical spelling: whole seconds decompose into `d`/`h`/`m`/`s` with zero parts omitted
    /// (`3600` → "1h", `90` → "1m30s"); fractional seconds stay as seconds ("0.5s").
    public static func normalize(seconds: Double) -> String {
        guard seconds == seconds.rounded() else { return "\(seconds)s" }
        var remaining = Int64(seconds)
        var text = ""
        for (symbol, size) in [("d", Int64(86400)), ("h", 3600), ("m", 60), ("s", 1)] where remaining >= size {
            text += "\(remaining / size)\(symbol)"
            remaining %= size
        }
        return text
    }
}
