// ConditionConfig — the typed config of the Condition action (PRD §7.2 A3, D-16, D-17).

import Foundation

/// A3 Condition: evaluates rules and routes to the `true` or `false` port (PRD §7.2 A3; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.condition`; rules editor in DESIGN §8).
public struct ConditionConfig: ActionConfig {
    /// How rule results combine (PRD §7.2 A3 `match`).
    public enum Match: String, CaseIterable, Sendable, Hashable {
        /// Every rule must pass.
        case all
        /// At least one rule must pass.
        case any
    }

    /// The thirteen rule operators (PRD §7.2 A3).
    public enum Operator: String, CaseIterable, Sendable, Hashable {
        case equal = "=="
        case notEqual = "!="
        case greaterThan = ">"
        case greaterThanOrEqual = ">="
        case lessThan = "<"
        case lessThanOrEqual = "<="
        case contains
        case startsWith = "starts_with"
        case endsWith = "ends_with"
        case matchesRegex = "matches_regex"
        case isNull = "is_null"
        case isNotNull = "is_not_null"
        case `in`

        /// Whether the operator reads a right side; `is_null` and `is_not_null` do not (D-16).
        public var takesRightSide: Bool {
            self != .isNull && self != .isNotNull
        }
    }

    /// One side of a rule: a template rendered at run time, or a typed literal (D-17).
    public enum RuleSide: Sendable, Hashable {
        /// A string containing `{{`, kept raw for the runner (ADR 0022 §2).
        case template(String)
        /// A literal: a bare `true`/`false`/`null`/number string is typed, quoted text is a string without its
        /// quotes, any other text is a string, and a non-string JSON value is kept as is (D-17). A
        /// `matches_regex` pattern is the exception: always the verbatim string.
        case literal(JSONValue)

        /// Classifies a config value (D-17).
        public init(_ value: JSONValue) {
            guard case let .string(text) = value else {
                self = .literal(value)
                return
            }
            self = Template.containsExpression(text) ? .template(text) : .literal(Self.typedLiteral(text))
        }

        /// The D-17 typing of bare rule text; surrounding whitespace is ignored for the typed forms.
        public static func typedLiteral(_ text: String) -> JSONValue {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch trimmed {
            case "true": return true
            case "false": return false
            case "null": return .null
            default: break
            }
            if let number = Operators.numeric(trimmed) {
                return .number(number)
            }
            if trimmed.count >= 2, let quote = trimmed.first, quote == "\"" || quote == "'", trimmed.last == quote {
                return .string(String(trimmed.dropFirst().dropLast()))
            }
            return .string(text)
        }
    }

    /// One rule row (PRD §7.2 A3 `{ left, operator, right }`).
    public struct Rule: Sendable, Hashable {
        /// The value tested.
        public var left: RuleSide
        /// The comparison.
        public var `operator`: Operator
        /// The value compared against; `nil` for `is_null` / `is_not_null`, which ignore a stored right side
        /// (D-16).
        public var right: RuleSide?
    }

    public static let actionType = ActionType.condition

    /// The rules, at least one.
    public var rules: [Rule]
    /// How rule results combine; `all` when absent (mockup default).
    public var match: Match

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// `rules` holds one element: the shape of every entry.
    public static let declaredOutputShape: JSONValue = [
        "result": ShapeLeaf.boolean,
        "rules": [["left_value": ShapeLeaf.any, "right_value": ShapeLeaf.any, "passed": ShapeLeaf.boolean]],
    ]

    private init(reading reader: inout ConfigReader) {
        match = reader.choice("match", default: .all)
        rules = []
        guard let value = reader.required("rules") else { return }
        guard let elements = value.arrayValue else {
            reader.reportType("rules", expected: "an array of rules", got: value)
            return
        }
        reader.rejectEmptyList("rules", noun: "rule")
        for (index, element) in elements.enumerated() {
            let field = "rules[\(index)]"
            guard let members = element.objectValue else {
                reader.report(field: field, "expected a rule object, got \(element.typeName).")
                continue
            }
            var nested = ConfigReader(members, prefix: field)
            let rule = Self.rule(&nested)
            reader.absorb(nested)
            if let rule {
                rules.append(rule)
            }
        }
    }

    private static func rule(_ reader: inout ConfigReader) -> Rule? {
        let left = reader.required("left").map(RuleSide.init)
        let op: Operator? = reader.required("operator").flatMap { reader.choice($0, field: reader.path("operator")) }
        guard let op else { return nil }
        guard op.takesRightSide else {
            return left.map { Rule(left: $0, operator: op, right: nil) }
        }
        guard let rawRight = reader.required("right") else { return nil }
        let right = op == .matchesRegex ? regexSide(rawRight, &reader) : RuleSide(rawRight)
        guard let left, let right else { return nil }
        return Rule(left: left, operator: op, right: right)
    }

    /// A `matches_regex` right side: a template, or pattern text kept verbatim (not D-17 typed, so `60` stays
    /// the pattern `60`) that must compile.
    private static func regexSide(_ value: JSONValue, _ reader: inout ConfigReader) -> RuleSide? {
        guard let text = value.stringValue else {
            reader.reportType("right", expected: "a regular expression string", got: value)
            return nil
        }
        guard !Template.containsExpression(text) else { return .template(text) }
        do {
            _ = try Regex(text)
        } catch {
            reader.report("right", "is not a valid regular expression: \(JSONValue.quote(text)).")
            return nil
        }
        return .literal(.string(text))
    }
}
