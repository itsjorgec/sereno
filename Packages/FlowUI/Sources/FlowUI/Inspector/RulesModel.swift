// RulesModel — the Condition rules editor's data (DESIGN §8 "rules", §12 #19; PRD §7.2 A3; D-16, D-17): rule rows
// over the raw `rules` array, the row edits, and the live "Against the sample event" verdicts computed by the
// engine's own ConditionExecutor so the inspector never grows a second evaluator (ADR 0027 §5). UIKit-free.

import FlowEngine
import Foundation

/// One rule row as the editor shows it: the raw left/right text and the operator.
public struct RuleRow: Sendable, Hashable {
    public var left: String
    public var `operator`: String
    public var right: String

    public init(left: String = "", operator: String = ConditionConfig.Operator.equal.rawValue, right: String = "") {
        self.left = left
        self.operator = `operator`
        self.right = right
    }

    /// Whether the right side shows (D-16: `is_null` / `is_not_null` hide it).
    public var showsRightSide: Bool {
        ConditionConfig.Operator(rawValue: self.operator)?.takesRightSide ?? true
    }
}

/// Reading, editing and evaluating `rules` (PRD §7.2 A3).
public enum RulesModel {
    /// The operators in the popup, PRD §7.2 A3 order.
    public static let operators: [String] = ConditionConfig.Operator.allCases.map(\.rawValue)

    /// The operator popup's rows: names that read between the two sides ("is less than"), the raw operator as
    /// secondary text where it differs (`<`, D-47).
    public static let operatorOptions: [FieldKind.Option] = ConditionConfig.Operator.allCases.map {
        FieldKind.Option(value: $0.rawValue, title: title(of: $0))
    }

    /// The name of `op` as it reads in "left <name> right".
    public static func title(of op: ConditionConfig.Operator) -> String {
        operatorTitles[op] ?? op.rawValue
    }

    static let operatorTitles: [ConditionConfig.Operator: String] = [
        .equal: "is equal to", .notEqual: "is not equal to", .greaterThan: "is greater than",
        .greaterThanOrEqual: "is at least", .lessThan: "is less than", .lessThanOrEqual: "is at most",
        .contains: "contains", .startsWith: "starts with", .endsWith: "ends with", .matchesRegex: "matches regex",
        .isNull: "is null", .isNotNull: "is not null", .in: "is one of",
    ]

    /// The name of a stored operator, the raw text when it is not one of the thirteen.
    public static func title(ofRaw raw: String) -> String {
        ConditionConfig.Operator(rawValue: raw).map(title(of:)) ?? raw
    }

    /// The rows of a raw `rules` value; non-object entries become empty rows so indices stay aligned with the
    /// engine's `rules[i]` issue paths.
    public static func rows(from value: JSONValue?) -> [RuleRow] {
        (value?.arrayValue ?? []).map { element in
            RuleRow(
                left: side(element["left"]),
                operator: element["operator"]?.stringValue ?? ConditionConfig.Operator.equal.rawValue,
                right: side(element["right"])
            )
        }
    }

    /// The raw `rules` value for `rows`; a hidden right side (D-16) is not written.
    public static func value(of rows: [RuleRow]) -> JSONValue {
        .array(rows.map { row in
            var members: [String: JSONValue] = ["left": .string(row.left), "operator": .string(row.operator)]
            if row.showsRightSide {
                members["right"] = .string(row.right)
            }
            return .object(members)
        })
    }

    static func side(_ value: JSONValue?) -> String {
        guard let value, !value.isNull else { return "" }
        return value.stringValue ?? value.description
    }

    // MARK: - Edits

    /// `rows` with an empty `==` rule appended ("+ Add rule").
    public static func adding(to rows: [RuleRow]) -> [RuleRow] {
        rows + [RuleRow()]
    }

    /// `rows` without row `index`.
    public static func removing(_ index: Int, from rows: [RuleRow]) -> [RuleRow] {
        guard rows.indices.contains(index) else { return rows }
        var result = rows
        result.remove(at: index)
        return result
    }

    /// `rows` with row `index` moved by `offset` (−1 up, +1 down); unchanged at the ends.
    public static func moving(_ index: Int, by offset: Int, in rows: [RuleRow]) -> [RuleRow] {
        let target = index + offset
        guard rows.indices.contains(index), rows.indices.contains(target) else { return rows }
        var result = rows
        result.swapAt(index, target)
        return result
    }

    // MARK: - Verdicts

    /// The live verdict: one entry per rule (`nil` when the rule cannot be evaluated yet — an empty side, an
    /// invalid operator, a template that does not render) and the combined result (`nil` while any rule is).
    public struct Verdict: Sendable, Hashable {
        public var rules: [Bool?]
        public var result: Bool?
        public var match: ConditionConfig.Match

        /// "Against the sample event: passes" / "fails" (DESIGN §8), or what is missing.
        public var summary: String {
            if rules.isEmpty {
                return "Add a rule to evaluate against the sample event."
            }
            guard let result else { return "Against the sample event: some rules are incomplete" }
            return "Against the sample event: " + (result ? "passes" : "fails")
        }

        /// The muted note after a verdict: how the rules combine.
        public var matchNote: String {
            match == .all ? "all rules must pass" : "any rule is enough"
        }
    }

    /// Evaluates each rule of `config` alone with the engine's ``ConditionExecutor`` against `context` (the
    /// template context of the sample event: trigger, upstream outputs, flow, now, env), then combines them by
    /// `match`.
    public static func verdict(config: [String: JSONValue], context: [String: JSONValue]) async -> Verdict {
        let match = config["match"]?.stringValue.flatMap(ConditionConfig.Match.init(rawValue:)) ?? .all
        let rules = config["rules"]?.arrayValue ?? []
        var results: [Bool?] = []
        for rule in rules {
            await results.append(evaluate(rule, context: context))
        }
        let known = results.compactMap(\.self)
        let result: Bool? = if known.count != results.count || results.isEmpty {
            nil
        } else {
            switch match {
            case .all: known.allSatisfy(\.self)
            case .any: known.contains(true)
            }
        }
        return Verdict(rules: results, result: result, match: match)
    }

    /// One rule through the executor; `nil` when the rule is invalid or does not evaluate.
    static func evaluate(_ rule: JSONValue, context: [String: JSONValue]) async -> Bool? {
        let config: [String: JSONValue] = ["rules": [rule], "match": "all"]
        guard rule["left"].map({ !($0.stringValue?.isEmpty ?? false) }) ?? false,
              ConditionConfig(config: config) != nil else { return nil }
        let action = Action(slug: "rule_preview", type: .condition, name: "Rule preview", config: config)
        let flow = Flow(slug: "rule_preview", name: "Rule preview", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: flow.version, startedAt: Date(timeIntervalSince1970: 0))
        let input = ExecutionInput(flow: flow, action: action, event: .null, context: context, run: run, attempt: 1)
        guard let result = try? await ConditionExecutor().execute(input) else { return nil }
        return result.output["result"]?.boolValue
    }
}
