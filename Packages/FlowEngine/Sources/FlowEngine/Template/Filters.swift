// Filters — the complete ADR 0022 §4 filter table (PRD §8).
//
// A name → spec table rather than one switch keeps every implementation small (SwiftLint complexity and
// body limits) and gives the parser (arity, unknown names) and the autocomplete one source of truth.

import Foundation

/// One filter's contract: its exact arity, whether it handles `null` input itself, whether its string
/// argument is an element expression, and its implementation (ADR 0022 §4).
struct FilterSpec: Sendable {
    /// The accepted argument counts (ADR 0022 §4: arity is exact).
    let arity: ClosedRange<Int>
    /// `default`, `json` and `to_string` handle `null`; every other filter returns `null` for it (§4).
    var acceptsNull = false
    /// `map:` and `filter:` take an expression in a string literal (§5).
    var takesExpression = false
    let apply: @Sendable (FilterCall) throws(TemplateError) -> JSONValue

    /// "1 argument", "0 to 1 arguments" — for `filterArity` messages.
    var arityDescription: String {
        let (lower, upper) = (arity.lowerBound, arity.upperBound)
        if lower != upper {
            return "\(lower) to \(upper) arguments"
        }
        return lower == 1 ? "1 argument" : "\(lower) arguments"
    }
}

/// The evaluated input and arguments of one filter application (ADR 0022 §4).
struct FilterCall {
    let application: FilterApplication
    let input: JSONValue
    let arguments: [JSONValue]
    /// From the filter name to the end of its arguments: where the filter's errors point.
    let range: SourceRange
    /// The outer context's `env` root (for `format_date`'s time zone).
    let environment: JSONValue

    /// `typeMismatch` for the input: "filter 'x' expects <expected>, got <type>" (never the value, §7).
    func mismatch(_ expected: String, got value: JSONValue? = nil) -> TemplateError {
        TemplateError(
            code: .typeMismatch,
            message: "filter '\(application.name)' expects \(expected), got \((value ?? input).typeName)",
            range: range
        )
    }

    func string() throws(TemplateError) -> String {
        guard case let .string(text) = input else { throw mismatch("a string") }
        return text
    }

    func number() throws(TemplateError) -> Double {
        guard case let .number(number) = input else { throw mismatch("a number") }
        return number
    }

    func array() throws(TemplateError) -> [JSONValue] {
        guard case let .array(elements) = input else { throw mismatch("an array") }
        return elements
    }

    func object() throws(TemplateError) -> [String: JSONValue] {
        guard case let .object(members) = input else { throw mismatch("an object") }
        return members
    }

    /// Every element as a number, or `typeMismatch` (for `sum`, `avg`, `min`, `max`).
    func numbers() throws(TemplateError) -> [Double] {
        var numbers: [Double] = []
        for element in try array() {
            guard case let .number(number) = element else { throw mismatch("an array of numbers", got: element) }
            numbers.append(number)
        }
        return numbers
    }

    /// The first argument as a string, or `typeMismatch`.
    func stringArgument(_ what: String) throws(TemplateError) -> String {
        guard case let .string(text) = arguments[0] else { throw mismatch(what, got: arguments[0]) }
        return text
    }
}

/// The filter table (ADR 0022 §4) and the implementations too long for a closure.
enum Filters {
    static let table: [String: FilterSpec] = [
        "default": FilterSpec(arity: 1 ... 1, acceptsNull: true) { call in
            isEmpty(call.input) ? call.arguments[0] : call.input
        },
        "round": FilterSpec(arity: 0 ... 1, apply: round),
        "format_date": FilterSpec(arity: 0 ... 1, apply: formatDate),
        "to_number": FilterSpec(arity: 0 ... 0, apply: toNumber),
        "to_string": FilterSpec(arity: 0 ... 0, acceptsNull: true) { .string(Operators.text(of: $0.input)) },
        "upper": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in try .string(call.string().uppercased()) },
        "lower": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in try .string(call.string().lowercased()) },
        "trim": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try .string(call.string().trimmingCharacters(in: .whitespacesAndNewlines))
        },
        "json": FilterSpec(arity: 0 ... 0, acceptsNull: true) { .string($0.input.description) },
        "parse_json": FilterSpec(arity: 0 ... 0, apply: parseJSON),
        "count": FilterSpec(arity: 0 ... 0, apply: count),
        "first": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in try call.array().first ?? .null },
        "last": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in try call.array().last ?? .null },
        "join": FilterSpec(arity: 1 ... 1, apply: join),
        "map": FilterSpec(arity: 1 ... 1, takesExpression: true, apply: map),
        "filter": FilterSpec(arity: 1 ... 1, takesExpression: true, apply: filter),
        "sum": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try Operators.finite(call.numbers().reduce(0, +), range: call.range)
        },
        "avg": FilterSpec(arity: 0 ... 0, apply: average),
        "min": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try call.numbers().min().map(JSONValue.number) ?? .null
        },
        "max": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try call.numbers().max().map(JSONValue.number) ?? .null
        },
        "keys": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try .array(call.object().keys.sorted().map(JSONValue.string))
        },
        "values": FilterSpec(arity: 0 ... 0) { call throws(TemplateError) in
            try .array(call.object().sorted { $0.key < $1.key }.map(\.value))
        },
    ]

    /// `default:` replaces `null`, `""`, `[]` and `{}` (ADR 0022 §4).
    static func isEmpty(_ value: JSONValue) -> Bool {
        value == .null || value == "" || value == [] || value == [:]
    }

    /// Rounds half away from zero to `n` decimals (ADR 0022 §4), in decimal so `2.675` → `2.68`.
    static func round(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let value = try call.number()
        var places = 0
        if let argument = call.arguments.first {
            guard let whole = argument.intValue, whole >= 0 else {
                throw call.mismatch("a whole number of decimal places of at least 0", got: argument)
            }
            places = whole
        }
        // Beyond 2^52 every Double is already whole.
        guard value.magnitude < 0x1p52 else { return .number(value) }
        guard var decimal = Decimal(string: String(value)) else { return .number(value) }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &decimal, places, .plain)
        guard let result = Double(rounded.description) else { return .number(value) }
        return .number(result)
    }

    /// ISO-8601 text (fractional seconds and offset optional) or Unix seconds → text in the pattern, in the
    /// `env.timezone` zone when the context names one, else the current zone (ADR 0022 §4). With a pattern the
    /// output is `en_US_POSIX`; without one it is the current locale's short month, day and time, no year
    /// (`Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()`, "Oct 2 at 11:31 PM" in en_US;
    /// D-44).
    /// The `DateFormatter` is made per call: it is not `Sendable`.
    static func formatDate(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let pattern = try call.arguments.isEmpty ? nil : call.stringArgument("a date pattern string")
        let date: Date
        switch call.input {
        case let .number(seconds):
            date = Date(timeIntervalSince1970: seconds)
        case let .string(text):
            date = try parseDate(text, call: call)
        case .null, .bool, .array, .object:
            throw call.mismatch("an ISO-8601 string or Unix seconds")
        }
        let timeZone = TimeZone(identifier: call.environment["timezone"]?.stringValue ?? "") ?? .current
        guard let pattern else {
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
            style.timeZone = timeZone
            return .string(date.formatted(style))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = pattern
        formatter.timeZone = timeZone
        return .string(formatter.string(from: date))
    }

    /// `Date.ISO8601FormatStyle` accepts fractional seconds and a `Z` or `±hh:mm` offset in one pass, is a
    /// `Sendable` value, and is two orders of magnitude cheaper to create than `ISO8601DateFormatter`.
    private static func parseDate(_ text: String, call: FilterCall) throws(TemplateError) -> Date {
        guard let date = try? Date.ISO8601FormatStyle().parse(text) else {
            throw TemplateError(
                code: .invalidDate,
                message: "filter 'format_date' got text that is not an ISO-8601 date",
                range: call.range
            )
        }
        return date
    }

    /// Number → itself; numeric string → number; `true`/`false` → 1/0 (ADR 0022 §4).
    static func toNumber(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        switch call.input {
        case .number:
            return call.input
        case let .bool(flag):
            return .number(flag ? 1 : 0)
        case let .string(text):
            guard let number = Operators.numeric(text) else { throw call.mismatch("a numeric string") }
            return .number(number)
        case .null, .array, .object:
            throw call.mismatch("a number, numeric string or boolean")
        }
    }

    /// String → value through `JSONDecoder` (ADR 0022 §7); malformed → `invalidJSON`.
    static func parseJSON(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let text = try call.string()
        do {
            return try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        } catch {
            throw TemplateError(
                code: .invalidJSON,
                message: "filter 'parse_json' got text that is not valid JSON",
                range: call.range
            )
        }
    }

    /// Array elements, object members, or string `Character`s (ADR 0022 §4).
    static func count(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        switch call.input {
        case let .array(elements): .number(Double(elements.count))
        case let .object(members): .number(Double(members.count))
        case let .string(text): .number(Double(text.count))
        case .null, .bool, .number: throw call.mismatch("an array, object or string")
        }
    }

    /// Scalars rendered as in a string template (ADR 0022 §2) and joined by the separator.
    static func join(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let separator = try call.stringArgument("a separator string")
        var parts: [String] = []
        for element in try call.array() {
            switch element {
            case .array, .object:
                throw call.mismatch("an array of scalars", got: element)
            case .null, .bool, .number, .string:
                parts.append(Operators.text(of: element))
            }
        }
        return .string(parts.joined(separator: separator))
    }

    /// The mean, or `null` for an empty array (ADR 0022 §4).
    static func average(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let numbers = try call.numbers()
        guard !numbers.isEmpty else { return .null }
        return try Operators.finite(numbers.reduce(0, +) / Double(numbers.count), range: call.range)
    }

    /// The element's scope inside `map:`/`filter:`: its members when it is an object, and always `item`
    /// (ADR 0022 §5). The outer context is not visible.
    static func scope(of element: JSONValue) -> [String: JSONValue] {
        var scope = element.objectValue ?? [:]
        scope["item"] = element
        return scope
    }

    /// The inner expression evaluated per element (ADR 0022 §5).
    static func map(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let elements = try call.array()
        guard let inner = call.application.inner else { return call.input }
        var results: [JSONValue] = []
        for element in elements {
            try results.append(Evaluator(context: scope(of: element), environment: call.environment).evaluate(inner))
        }
        return .array(results)
    }

    /// The elements for which the inner expression is truthy (ADR 0022 §3, §5).
    static func filter(_ call: FilterCall) throws(TemplateError) -> JSONValue {
        let elements = try call.array()
        guard let inner = call.application.inner else { return call.input }
        var kept: [JSONValue] = []
        for element in elements {
            let verdict = try Evaluator(context: scope(of: element), environment: call.environment).evaluate(inner)
            if Operators.isTruthy(verdict) {
                kept.append(element)
            }
        }
        return .array(kept)
    }
}
