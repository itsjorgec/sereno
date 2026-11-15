// ConditionExecutor — A3 Condition (PRD §7.2 A3, D-16, D-17; ADR 0023 §5).

/// Evaluates the rules and leaves on `true` or `false` according to `match` (PRD §7.2 A3).
///
/// Emits `{ "result": Bool, "rules": [ { "left_value", "right_value", "passed" } ] }`; a side written as a
/// template is rendered to its typed value, a literal is typed per D-17 by ``ConditionConfig``. A rule that
/// cannot be evaluated (ordering an object, say) fails rather than erroring; only an invalid rendered
/// `matches_regex` pattern throws `invalid_regex`.
public struct ConditionExecutor: ActionExecutor {
    public init() {}

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try ActionError.decode(ConditionConfig.self, from: input.action)
        var rules: [JSONValue] = []
        var passes: [Bool] = []
        for rule in config.rules {
            let left = try Self.value(of: rule.left, input.context)
            let right = try rule.right.map { try Self.value(of: $0, input.context) } ?? .null
            let passed = try ConditionOperators.evaluate(rule.operator, left, right)
            passes.append(passed)
            var entry: [String: JSONValue] = ["left_value": left, "right_value": right, "passed": .bool(passed)]
            if rule.operator == .matchesRegex,
               let warning = ConditionOperators.regexLimitWarning(left, pattern: right)
            {
                entry["warning"] = .string(warning)
            }
            rules.append(.object(entry))
        }
        let result = switch config.match {
        case .all: passes.allSatisfy(\.self)
        case .any: passes.contains(true)
        }
        return ExecutionResult(output: ["result": .bool(result), "rules": .array(rules)], port: result ? .true : .false)
    }

    private static func value(
        of side: ConditionConfig.RuleSide,
        _ context: [String: JSONValue]
    ) throws(TemplateError) -> JSONValue {
        switch side {
        case let .template(source): try Template.render(source, context: context)
        case let .literal(value): value
        }
    }
}

/// The thirteen rule operators over rendered values (PRD §7.2 A3, D-17).
enum ConditionOperators {
    static func evaluate(_ op: ConditionConfig.Operator, _ left: JSONValue, _ right: JSONValue) throws -> Bool {
        switch op {
        case .equal: Operators.looselyEqual(left, right)
        case .notEqual: !Operators.looselyEqual(left, right)
        case .greaterThan, .greaterThanOrEqual, .lessThan, .lessThanOrEqual: order(op, left, right)
        case .contains: contains(left, right)
        case .in: contains(right, left, keys: false)
        case .startsWith: Operators.text(of: left).hasPrefix(Operators.text(of: right))
        case .endsWith: Operators.text(of: left).hasSuffix(Operators.text(of: right))
        case .matchesRegex: try matches(left, pattern: right)
        case .isNull: left.isNull
        case .isNotNull: !left.isNull
        }
    }

    private static let orderings: [ConditionConfig.Operator: BinaryOperator] = [
        .greaterThan: .greater,
        .greaterThanOrEqual: .greaterOrEqual,
        .lessThan: .less,
        .lessThanOrEqual: .lessOrEqual,
    ]

    /// D-17 ordering (the template language's): numeric when both sides are numeric, Unicode scalar order for
    /// two strings, `false` with a `null` side, and `false` — not an error — for any other pair.
    static func order(_ op: ConditionConfig.Operator, _ left: JSONValue, _ right: JSONValue) -> Bool {
        guard let binary = orderings[op] else { return false }
        let result = try? Operators.order(binary, left, right, range: SourceRange(start: 0, end: 0))
        return result == .bool(true)
    }

    /// `contains` (and, with the sides swapped and `keys: false`, `in`): a string contains the other side's
    /// text, an array an element loosely equal to it, an object (`contains` only) a key equal to its text.
    static func contains(_ container: JSONValue, _ element: JSONValue, keys: Bool = true) -> Bool {
        switch container {
        case let .string(text):
            let needle = Operators.text(of: element)
            return needle.isEmpty || text.contains(needle)
        case let .array(elements):
            return elements.contains { Operators.looselyEqual($0, element) }
        case let .object(members):
            return keys && members[Operators.text(of: element)] != nil
        case .null, .bool, .number:
            return false
        }
    }

    /// `matches_regex` limits (a pattern built from event data is the user's risk; these bound the damage).
    static let maximumRegexTextBytes = 64 * 1024
    static let maximumRegexPatternLength = 512

    /// Why a `matches_regex` rule is `false` without being run, or `nil` when it runs: the left text is over
    /// 64 KB (UTF-8) or the pattern is over 512 characters. The rule's output entry carries it as `warning`.
    static func regexLimitWarning(_ left: JSONValue, pattern: JSONValue) -> String? {
        if Operators.text(of: pattern).count > maximumRegexPatternLength {
            return "The matches_regex pattern is longer than 512 characters; the rule is false."
        }
        if Operators.text(of: left).utf8.count > maximumRegexTextBytes {
            return "The text matched by matches_regex is longer than 64 KB; the rule is false."
        }
        return nil
    }

    /// Whether the pattern (the right side's text) matches anywhere in the left side's text; `false` when a
    /// limit in ``regexLimitWarning(_:pattern:)`` is exceeded.
    static func matches(_ left: JSONValue, pattern: JSONValue) throws -> Bool {
        if regexLimitWarning(left, pattern: pattern) != nil {
            return false
        }
        let regex: Regex<AnyRegexOutput>
        do {
            regex = try Regex(Operators.text(of: pattern))
        } catch {
            throw ActionError(
                code: ActionError.RunnerCode.invalidRegex,
                message: "The matches_regex pattern is not a valid regular expression."
            )
        }
        return Operators.text(of: left).contains(regex)
    }
}
