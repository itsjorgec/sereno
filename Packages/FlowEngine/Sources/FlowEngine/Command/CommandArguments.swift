// CommandArguments — typed parameter values to argv (ADR 0042 §4 "Argv mapping", §5 "Parameter values").

import Foundation

/// Builds the argv of a Run Command from rendered parameter values (ADR 0042 §5). Pure: no I/O, no logging, and no
/// error message ever contains a value. Each value becomes exactly one argv entry (or none, or a flag and the value);
/// `NSUserUnixTask` does no shell expansion, so nothing here quotes.
public enum CommandArguments {
    /// The longest value, in UTF-8 bytes.
    public static let maxValueBytes = 1024
    /// A string parameter's length limit when the header gives no `max`.
    public static let defaultStringMaxLength = 256
    /// A string parameter's pattern when the header gives none (anchored implicitly).
    public static let defaultStringPattern = "[A-Za-z0-9._:/@+ -]*"

    /// The result of ``build(spec:values:)``.
    public struct Built: Sendable, Hashable {
        /// The arguments, in declaration order, as passed to the script.
        public var argv: [String]
        /// The typed values passed (defaults included), by parameter id: the `params` of the emitted event.
        public var params: [String: JSONValue]
        /// `params` keys the header does not declare, sorted: ignored, with a warning in the step record.
        public var ignoredKeys: [String]

        public init(argv: [String], params: [String: JSONValue], ignoredKeys: [String]) {
            self.argv = argv
            self.params = params
            self.ignoredKeys = ignoredKeys
        }
    }

    /// One parameter value after its checks: the typed value and its argv text.
    public struct CheckedValue: Sendable, Hashable {
        /// The typed value (a number for integer / number, a boolean for boolean, else a string).
        public var value: JSONValue
        /// The text passed in argv.
        public var text: String
    }

    /// The argv for `spec` from `values` (rendered by the template engine, ADR 0022), in declaration order. A
    /// value that is `null` or the empty string counts as absent; an absent value takes the default, and with no
    /// default adds nothing (or fails `Required by the script.` when required).
    public static func build(spec: CommandSpec, values: [String: JSONValue]) throws(CommandArgumentError) -> Built {
        var argv: [String] = []
        var passed: [String: JSONValue] = [:]
        for param in spec.params {
            // `JSONValue` is nil-literal convertible, so the absent case is spelled out.
            let given: JSONValue? = values[param.id].flatMap { isAbsent($0) ? JSONValue?.none : $0 }
            guard let raw = given ?? param.defaultValue else {
                if param.isRequired {
                    throw CommandArgumentError(parameter: param.id, rule: .required)
                }
                continue
            }
            let checked: CheckedValue
            switch check(raw, for: param) {
            case let .success(value): checked = value
            case let .failure(rule): throw CommandArgumentError(parameter: param.id, rule: rule)
            }
            passed[param.id] = checked.value
            argv += entries(for: param, checked)
        }
        let declared = Set(spec.params.map(\.id))
        let ignored = values.keys.filter { !declared.contains($0) }.sorted()
        return Built(argv: argv, params: passed, ignoredKeys: ignored)
    }

    /// Checks one present value against `param`'s type and rules (ADR 0042 §5); the inspector uses it for literals
    /// and the header parser for `default`. The first failing rule is returned; it never names the value.
    public static func check(_ value: JSONValue, for param: CommandParam) -> Result<CheckedValue, CommandParamRule> {
        let text: String
        switch value {
        case let .string(string): text = string
        case let .number(number):
            guard number.isFinite else { return .failure(.notFinite) }
            text = decimalText(number)
        case let .bool(flag): text = flag ? "true" : "false"
        case .null, .array, .object: return .failure(.notScalar)
        }
        if text.contains(CredentialPlaceholder.prefix) {
            return .failure(.credential)
        }
        if text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return .failure(.controlCharacter)
        }
        if text.utf8.count > maxValueBytes {
            return .failure(.tooLong)
        }
        // Bytes, not grapheme clusters: "-\u{301}rf" is one cluster that is not "-", yet argv starts with 0x2D.
        if text.utf8.first == UInt8(ascii: "-") {
            return .failure(.leadingDash)
        }
        if let first = text.unicodeScalars.first, hidesLead(first) {
            return .failure(.leadingMark)
        }
        return typed(value, text: text, param: param)
    }

    // MARK: - Types

    /// A combining mark (M*) or format character (Cf) first would attach to, or hide, whatever the script prints
    /// before the value; refused so a value always starts with a visible character of its own.
    static func hidesLead(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .format: true
        default: false
        }
    }

    private static func typed(
        _ value: JSONValue,
        text: String,
        param: CommandParam
    ) -> Result<CheckedValue, CommandParamRule> {
        switch param.type {
        case .string: string(text, param)
        case .integer: integer(value, text: text, param)
        case .number: number(value, text: text, param)
        case .boolean: boolean(value, text: text)
        case let .enumeration(members):
            if members.contains(text) {
                .success(CheckedValue(value: .string(text), text: text))
            } else {
                .failure(.notMember(members))
            }
        }
    }

    private static func string(_ text: String, _ param: CommandParam) -> Result<CheckedValue, CommandParamRule> {
        let length = Double(text.count)
        if let min = param.min, length < min {
            return .failure(.lengthBelow(Int(min)))
        }
        let max = param.max ?? Double(defaultStringMaxLength)
        if length > max {
            return .failure(.lengthAbove(Int(max)))
        }
        if let pattern = param.pattern {
            guard fullyMatches(text, pattern: pattern) else { return .failure(.patternMismatch) }
        } else if !fullyMatches(text, pattern: defaultStringPattern) {
            return .failure(.defaultPatternMismatch)
        }
        return .success(CheckedValue(value: .string(text), text: text))
    }

    private static func integer(
        _ value: JSONValue,
        text: String,
        _ param: CommandParam
    ) -> Result<CheckedValue, CommandParamRule> {
        let number: Double
        switch value {
        case let .number(raw):
            guard raw == raw.rounded() else { return .failure(.notWholeNumber) }
            number = raw
        case .string where !text.isEmpty && text.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) }:
            guard let parsed = Double(text), parsed <= 9_007_199_254_740_992 else { return .failure(.notWholeNumber) }
            number = parsed
        default:
            return .failure(.notWholeNumber)
        }
        guard abs(number) <= 9_007_199_254_740_992 else { return .failure(.notWholeNumber) }
        if let rule = rangeRule(number, param) {
            return .failure(rule)
        }
        return .success(CheckedValue(value: .number(number), text: decimalText(number)))
    }

    private static func number(
        _ value: JSONValue,
        text: String,
        _ param: CommandParam
    ) -> Result<CheckedValue, CommandParamRule> {
        let number: Double
        switch value {
        case let .number(raw):
            number = raw
        case .string where isDecimalLiteral(text):
            guard let parsed = Double(text), parsed.isFinite else { return .failure(.notNumber) }
            number = parsed
        default:
            return .failure(.notNumber)
        }
        if let rule = rangeRule(number, param) {
            return .failure(rule)
        }
        return .success(CheckedValue(value: .number(number), text: decimalText(number)))
    }

    private static func boolean(_ value: JSONValue, text: String) -> Result<CheckedValue, CommandParamRule> {
        switch value {
        case let .bool(flag): .success(CheckedValue(value: .bool(flag), text: text))
        case .string where text == "true" || text == "false":
            .success(CheckedValue(value: .bool(text == "true"), text: text))
        default: .failure(.notBoolean)
        }
    }

    private static func rangeRule(_ number: Double, _ param: CommandParam) -> CommandParamRule? {
        if let min = param.min, number < min {
            return .below(min)
        }
        if let max = param.max, number > max {
            return .above(max)
        }
        return nil
    }

    // MARK: - argv

    private static func entries(for param: CommandParam, _ checked: CheckedValue) -> [String] {
        guard let flag = param.flag else { return [checked.text] }
        if param.type == .boolean {
            return checked.value == .bool(true) ? [flag.name] : []
        }
        return flag.joined ? [flag.name + "=" + checked.text] : [flag.name, checked.text]
    }

    // MARK: - Helpers

    private static func isAbsent(_ value: JSONValue) -> Bool {
        value.isNull || value == .string("")
    }

    /// `12`, `12.5`, `0.25`: digits with at most one fraction part, no sign and no exponent.
    static func isDecimalLiteral(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1 ... 2).contains(parts.count) else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy { ("0" ... "9").contains($0) } }
    }

    /// Whether `pattern` (an ICU regular expression) matches the whole of `text`; `false` when it does not compile.
    public static func fullyMatches(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: "\\A(?:" + pattern + ")\\z") else { return false }
        let range = NSRange(text.startIndex ..< text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    /// The shortest decimal text of a finite number, never with an exponent: `3`, `0.1`, `0.00001`,
    /// `10000000000000000` (ADR 0042 §5).
    public static func decimalText(_ number: Double) -> String {
        if number == number.rounded(), abs(number) < 1e15 {
            return String(Int64(number))
        }
        let shortest = "\(number)"
        guard let exponentIndex = shortest.firstIndex(where: { $0 == "e" || $0 == "E" }),
              let exponent = Int(shortest[shortest.index(after: exponentIndex)...])
        else {
            return shortest.hasSuffix(".0") ? String(shortest.dropLast(2)) : shortest
        }
        let negative = number < 0
        let unsigned = shortest[..<exponentIndex].drop { $0 == "-" }
        let pointOffset = unsigned.firstIndex(of: ".").map { unsigned.distance(from: unsigned.startIndex, to: $0) }
            ?? unsigned.count
        let digits = unsigned.replacingOccurrences(of: ".", with: "")
        let newPoint = pointOffset + exponent
        // Zeros on the left for a small number, on the right for a large one, then the point after `point` digits.
        let padded = newPoint <= 0
            ? String(repeating: "0", count: 1 - newPoint) + digits
            : digits + String(repeating: "0", count: max(0, newPoint - digits.count))
        let point = max(newPoint, 1)
        let fraction = padded.dropFirst(point)
        let result = fraction.isEmpty ? String(padded.prefix(point)) : padded.prefix(point) + "." + fraction
        return (negative ? "-" : "") + result
    }
}

/// A parameter value failed (ADR 0042 §5): `command_param_invalid`, or `credential_misuse` for a credential. The
/// message names the parameter and the rule, never the value (D-167 "<param>: <rule>").
public struct CommandArgumentError: Error, Sendable, Hashable {
    /// The parameter id.
    public var parameter: String
    public var rule: CommandParamRule

    public init(parameter: String, rule: CommandParamRule) {
        self.parameter = parameter
        self.rule = rule
    }

    /// `credential_misuse` for ``CommandParamRule/credential``, else `command_param_invalid`.
    public var code: RunCommandErrorCode {
        rule == .credential ? .credentialMisuse : .paramInvalid
    }

    /// D-167: "<param>: <rule>", or the credential sentence on its own.
    public var message: String {
        rule == .credential ? rule.message : parameter + ": " + rule.message
    }
}

/// The rule a parameter value broke (ADR 0042 §5); ``message`` is the D-166 text.
public enum CommandParamRule: Error, Sendable, Hashable {
    case required
    /// An array, an object or `null` where a scalar was needed.
    case notScalar
    case controlCharacter
    /// Over ``CommandArguments/maxValueBytes`` UTF-8 bytes.
    case tooLong
    case leadingDash
    case leadingMark
    /// A `$credential:` placeholder in the rendered value (or a credential template, from the config check).
    case credential
    /// The header's `pattern` did not match the whole value.
    case patternMismatch
    /// The default string pattern did not match.
    case defaultPatternMismatch
    case lengthBelow(Int)
    case lengthAbove(Int)
    case notWholeNumber
    case notNumber
    case notFinite
    case below(Double)
    case above(Double)
    case notBoolean
    case notMember([String])

    /// The D-166 rule sentence.
    public var message: String {
        switch self {
        case .required: "Required by the script."
        case .notScalar: "Must be text, a number or true/false."
        case .controlCharacter: "Can't contain control characters or line breaks."
        case .tooLong: "Must be at most \(CommandArguments.maxValueBytes) bytes."
        case .leadingDash: "Can't start with “-”."
        case .leadingMark: "Can't start with an accent or an invisible character."
        case .credential: "A credential can't be passed to a script."
        case .patternMismatch: "Doesn't match the script's pattern."
        case .defaultPatternMismatch: "Use letters, digits, spaces and . _ : / @ + - only."
        case let .lengthBelow(count): "Must be at least \(count) characters."
        case let .lengthAbove(count): "Must be at most \(count) characters."
        case .notWholeNumber: "Must be a whole number."
        case .notNumber, .notFinite: "Must be a number."
        case let .below(min): "Must be \(CommandArguments.decimalText(min)) or more."
        case let .above(max): "Must be \(CommandArguments.decimalText(max)) or less."
        case .notBoolean: "Must be true or false."
        case let .notMember(members): "Must be one of \(members.joined(separator: ", "))."
        }
    }
}
