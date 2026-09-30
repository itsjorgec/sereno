// ConditionConfigTests — rules, the 13 operators and D-17 literal typing (PRD §7.2 A3, D-16, D-17).

import FlowEngine
import Testing

@Suite("ConditionConfig")
struct ConditionConfigTests {
    private typealias Side = ConditionConfig.RuleSide

    private static func config(_ rules: JSONValue, match: JSONValue? = nil) -> [String: JSONValue] {
        var config: [String: JSONValue] = ["rules": rules]
        config["match"] = match
        return config
    }

    @Test("The sample Flow's rules decode: templates on the left, a typed literal on the right")
    func sampleDecodes() throws {
        let rules: JSONValue = [
            ["left": "{{ now | format_date: 'HH:mm' }}", "operator": ">=", "right": "{{ env.sunset }}"],
            ["left": "{{ trigger.value }}", "operator": "==", "right": "true"],
        ]
        let decoded = try #require(ConditionConfig(config: Self.config(rules, match: "any")))
        #expect(decoded.match == .any)
        #expect(decoded.rules.count == 2)
        #expect(decoded.rules[0].left == .template("{{ now | format_date: 'HH:mm' }}"))
        #expect(decoded.rules[0].operator == .greaterThanOrEqual)
        #expect(decoded.rules[1].right == .literal(true))
        #expect(ConditionConfig(config: Self.config(rules))?.match == .all)
        #expect(ConditionConfig.actionType == .condition)
    }

    @Test("D-17: bare rule text is typed; quoted text and other text are strings", arguments: [
        ("true", JSONValue.bool(true)), ("false", false), ("null", .null), ("60", 60), ("-1.5", -1.5),
        ("1e3", 1000), (" 60 ", 60), ("on", "on"), ("\"60\"", "60"), ("'true'", "true"), ("\"\"", ""),
        ("'x\"", "'x\""), ("\"", "\""), ("", ""), ("True", "True"), ("0x10", "0x10"), (" on ", " on "),
    ])
    func literalTyping(text: String, expected: JSONValue) {
        #expect(Side.typedLiteral(text) == expected)
        #expect(Side(.string(text)) == .literal(expected))
    }

    @Test("D-17: a string with {{ is a template; non-string JSON stays as is")
    func sideClassification() {
        #expect(Side("{{ a }}") == .template("{{ a }}"))
        #expect(Side("x {{ a }} y") == .template("x {{ a }} y"))
        #expect(Side(.number(3)) == .literal(3))
        #expect(Side(.bool(false)) == .literal(false))
        #expect(Side(["a", 1]) == .literal(["a", 1]))
        #expect(Side(.null) == .literal(.null))
    }

    @Test("All 13 operators decode (PRD §7.2 A3)", arguments: ConditionConfig.Operator.allCases)
    func operators(op: ConditionConfig.Operator) throws {
        let rule: JSONValue = ["left": "{{ trigger.value }}", "operator": .string(op.rawValue), "right": "5"]
        let decoded = try #require(ConditionConfig(config: Self.config([rule])))
        #expect(decoded.rules[0].operator == op)
        let expectsRight = op != .isNull && op != .isNotNull
        #expect(op.takesRightSide == expectsRight)
        #expect((decoded.rules[0].right != nil) == expectsRight)
    }

    @Test("The operator set is exactly PRD §7.2 A3's thirteen")
    func operatorSet() {
        let expected = [
            "==", "!=", ">", ">=", "<", "<=", "contains", "starts_with", "ends_with", "matches_regex", "is_null",
            "is_not_null", "in",
        ]
        #expect(ConditionConfig.Operator.allCases.map(\.rawValue) == expected)
    }

    @Test("D-16: is_null / is_not_null need no right side, and a present one is ignored")
    func nullOperators() throws {
        let rules: JSONValue = [
            ["left": "{{ a }}", "operator": "is_null"],
            ["left": "{{ a }}", "operator": "is_not_null", "right": "whatever"],
        ]
        let decoded = try #require(ConditionConfig(config: Self.config(rules)))
        #expect(decoded.rules.allSatisfy { $0.right == nil })
    }

    @Test("matches_regex: a literal pattern must compile and is kept verbatim")
    func regex() throws {
        let good: JSONValue = [["left": "{{ a }}", "operator": "matches_regex", "right": "^\\d+$"]]
        #expect(try #require(ConditionConfig(config: Self.config(good))).rules[0].right == .literal("^\\d+$"))
        let numeric: JSONValue = [["left": "{{ a }}", "operator": "matches_regex", "right": "60"]]
        #expect(try #require(ConditionConfig(config: Self.config(numeric))).rules[0].right == .literal("60"))
        let templated: JSONValue = [["left": "{{ a }}", "operator": "matches_regex", "right": "{{ b }}"]]
        #expect(try #require(ConditionConfig(config: Self.config(templated))).rules[0].right == .template("{{ b }}"))

        let bad: JSONValue = [["left": "{{ a }}", "operator": "matches_regex", "right": "(unclosed"]]
        let issue = try #require(ConfigCheck.only(ConditionConfig.self, Self.config(bad)))
        #expect(issue.field == "rules[0].right")
        #expect(issue.message.contains("not a valid regular expression"))
        let wrongType: JSONValue = [["left": "{{ a }}", "operator": "matches_regex", "right": 5]]
        #expect(ConfigCheck.only(ConditionConfig.self, Self.config(wrongType))?.message
            == "expected a regular expression string, got number.")
    }

    @Test("Issues carry rule field paths")
    func issues() {
        #expect(ConfigCheck.fields(ConditionConfig.self, [:]) == ["rules"])
        #expect(ConfigCheck.only(ConditionConfig.self, [:])?.message == "is required.")
        #expect(ConfigCheck.fields(ConditionConfig.self, ["rules": "x"]) == ["rules"])
        #expect(ConfigCheck.only(ConditionConfig.self, ["rules": []])?.message == "must list at least one rule.")
        #expect(ConfigCheck.fields(ConditionConfig.self, Self.config([["left": "a"]], match: "some")) == [
            "match", "rules[0].operator",
        ])
        #expect(ConfigCheck.fields(ConditionConfig.self, Self.config([1])) == ["rules[0]"])
        #expect(ConfigCheck.fields(ConditionConfig.self, Self.config([["operator": "=="]])) == [
            "rules[0].left", "rules[0].right",
        ])
        #expect(ConfigCheck.fields(ConditionConfig.self, Self.config([["operator": "is_null"]])) == ["rules[0].left"])
        let unknown = ConfigCheck.only(ConditionConfig.self, Self.config([["left": "a", "operator": "~=", "right": 1]]))
        #expect(unknown?.field == "rules[0].operator")
        #expect(unknown?.message.hasPrefix("must be one of \"==\", \"!=\"") == true)
        #expect(unknown?.message.hasSuffix("got \"~=\".") == true)
        let typed = ConfigCheck.only(ConditionConfig.self, Self.config([["left": "a", "operator": 1, "right": 1]]))
        #expect(typed?.message == "expected a string, got number.")
        #expect(ConditionConfig(config: Self.config([["left": "a"]])) == nil)
    }

    @Test("Declared output shape (PRD §7.2 A3 Emits)")
    func shape() {
        let shape = ConditionConfig.declaredOutputShape
        #expect(ConfigCheck.keys(shape) == ["result", "rules"])
        #expect(ConfigCheck.keys(shape["rules"]?[0] ?? .null) == ["left_value", "right_value", "passed"])
    }
}
