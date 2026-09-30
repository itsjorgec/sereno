// DurationLiteral — the duration grammar shared by Delay and the Schedule `interval` mode
// (PRD §7.2 A5, ADR 0024, DESIGN §8 duration field).

import Foundation

/// A positive duration written as `30s`, `5m`, `2h`, `1d`, a combination in descending unit order (`1h30m`),
/// a bare number of seconds (`90`, `1.5`), or a JSON number of seconds (PRD §7.2 A5; ADR 0024 `interval`;
/// DESIGN §8 "accepting `30s`, `5m`, `2h` or seconds").
///
/// Unit components are whole numbers and each unit appears at most once. Surrounding whitespace is ignored.
/// Zero, negative, non-finite and malformed values are rejected with a message that names the grammar.
public struct DurationLiteral: Sendable, Hashable {
    /// The duration in seconds; always finite and greater than zero.
    public let seconds: Double

    /// Why a duration did not parse; `message` is shown in the inspector next to the field (DESIGN §8).
    public struct ParseError: Error, Sendable, Hashable {
        /// Human-readable and self-contained ("must be greater than zero").
        public let message: String
    }

    /// The units in the order they must appear, with their length in seconds.
    private static let units: [(symbol: Character, seconds: Double)] = [
        ("d", 86400), ("h", 3600), ("m", 60), ("s", 1),
    ]

    private static let grammar = "expected a duration such as 30s, 5m, 2h, 1h30m or a number of seconds"

    /// Parses the text form.
    public init(_ text: String) throws(ParseError) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ParseError(message: DurationLiteral.grammar + ", got an empty string.")
        }
        if let number = Operators.numeric(trimmed) {
            try self.init(seconds: number)
            return
        }
        guard let total = DurationLiteral.unitSeconds(trimmed) else {
            throw ParseError(message: DurationLiteral.grammar + ", got \(JSONValue.quote(text)).")
        }
        try self.init(seconds: total)
    }

    /// Parses a config value: a JSON number of seconds or a string in the text form.
    public init(_ value: JSONValue) throws(ParseError) {
        switch value {
        case let .number(number):
            try self.init(seconds: number)
        case let .string(text):
            try self.init(text)
        case .null, .bool, .array, .object:
            throw ParseError(message: DurationLiteral.grammar + ", got \(value.typeName).")
        }
    }

    /// Wraps a number of seconds, rejecting zero, negative and non-finite values.
    public init(seconds: Double) throws(ParseError) {
        guard seconds.isFinite, seconds > 0 else {
            throw ParseError(message: "must be greater than zero.")
        }
        self.seconds = seconds
    }

    /// The total of a `1h30m`-style text, or `nil` when it does not match the unit grammar.
    private static func unitSeconds(_ text: String) -> Double? {
        var total = 0.0
        var digits = ""
        var nextUnit = 0
        for character in text {
            if character.isASCII, character.isNumber {
                digits.append(character)
                continue
            }
            let remaining = units[nextUnit...]
            guard !digits.isEmpty, let index = remaining.firstIndex(where: { $0.symbol == character }),
                  let amount = Double(digits) else { return nil }
            total += amount * units[index].seconds
            digits = ""
            nextUnit = index + 1
        }
        return digits.isEmpty ? total : nil
    }
}
