// ConditionExecutorTests — the thirteen operators and the executor (PRD §7.2 A3, D-16, D-17).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Condition executor (PRD §7.2 A3)")
struct ConditionExecutorTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let op: ConditionConfig.Operator
        let left: JSONValue
        let right: JSONValue
        let expected: Bool

        init(_ left: JSONValue, _ op: ConditionConfig.Operator, _ right: JSONValue, _ expected: Bool) {
            self.left = left
            self.op = op
            self.right = right
            self.expected = expected
        }

        var testDescription: String {
            "\(left) \(op.rawValue) \(right) → \(expected)"
        }
    }

    static let cases: [Case] = [
        // == / != loose (D-17)
        Case(75, .equal, "75", true), Case("75.0", .equal, 75, true), Case("on", .equal, "on", true),
        Case(true, .equal, "true", false), Case(.null, .equal, .null, true), Case(["a": 1], .equal, ["a": 1], true),
        Case(75, .notEqual, "75", false), Case("a", .notEqual, "b", true),
        // ordering (D-17)
        Case(75, .greaterThan, 70, true), Case("75", .greaterThan, 70, true), Case(70, .greaterThan, 70, false),
        Case(70, .greaterThanOrEqual, "70", true), Case(69, .greaterThanOrEqual, 70, false),
        Case("apple", .lessThan, "banana", true), Case("b", .lessThan, "a", false), Case(3, .lessThan, 10, true),
        Case("10", .lessThan, "9", false), Case("a", .lessThanOrEqual, "a", true), Case(
            11,
            .lessThanOrEqual,
            10,
            false
        ),
        Case(.null, .lessThan, 5, false), Case(5, .greaterThan, .null, false), Case(
            .null,
            .lessThanOrEqual,
            .null,
            false
        ),
        Case(["a": 1], .greaterThan, 1, false), Case(true, .lessThan, 2, false), Case(
            [1],
            .greaterThanOrEqual,
            [1],
            false
        ),
        // contains
        Case("living room", .contains, "room", true), Case("living room", .contains, "kitchen", false),
        Case("x", .contains, "", true), Case("a5", .contains, 5, true),
        Case([1, 2, 3], .contains, "2", true), Case([1, 2, 3], .contains, 4, false),
        Case(["temp": 1], .contains, "temp", true), Case(["temp": 1], .contains, "hum", false),
        Case(42, .contains, 4, false), Case(.null, .contains, "", false),
        // starts_with / ends_with (text of both sides)
        Case("sensor_1", .startsWith, "sensor", true), Case("sensor_1", .startsWith, "lamp", false),
        Case(1234, .startsWith, 12, true), Case("sensor_1", .endsWith, "_1", true), Case(
            "sensor_1",
            .endsWith,
            2,
            false
        ),
        // matches_regex
        Case("temp=72", .matchesRegex, "\\d+", true), Case("temp", .matchesRegex, "^\\d+$", false),
        Case(72, .matchesRegex, "^7", true),
        // is_null / is_not_null (right ignored, D-16)
        Case(.null, .isNull, .null, true), Case(0, .isNull, .null, false),
        Case("", .isNotNull, .null, true), Case(.null, .isNotNull, .null, false),
        // in
        Case("2", .in, [1, 2, 3], true), Case(4, .in, [1, 2, 3], false), Case("room", .in, "living room", true),
        Case(5, .in, "a5", true), Case("temp", .in, ["temp": 1], false), Case(1, .in, 1, false),
    ]

    @Test("Operator table (D-17)", arguments: cases)
    func operators(_ testCase: Case) throws {
        #expect(try ConditionOperators.evaluate(testCase.op, testCase.left, testCase.right) == testCase.expected)
    }

    @Test("Every operator is covered by the table")
    func tableCoversEveryOperator() {
        #expect(Set(Self.cases.map(\.op)) == Set(ConditionConfig.Operator.allCases))
    }

    @Test("An invalid rendered pattern throws invalid_regex")
    func invalidRegex() {
        #expect(throws: ActionError(
            code: "invalid_regex",
            message: "The matches_regex pattern is not a valid regular expression."
        )) {
            try ConditionOperators.matches("x", pattern: "(")
        }
    }

    @Test("matches_regex caps its input: 64 KB of text, 512 characters of pattern; catastrophic pattern returns")
    func regexLimits() throws {
        let clock = ContinuousClock()
        var result = true
        let elapsed = try clock.measure {
            result = try ConditionOperators.matches(
                .string(String(repeating: "a", count: 70 * 1024) + "!"),
                pattern: "(a+)+$"
            )
        }
        #expect(!result)
        #expect(elapsed < PerfBudget.scaled(.seconds(2)))
        #expect(ConditionOperators.regexLimitWarning(.string(String(repeating: "a", count: 70 * 1024)), pattern: "a")
            == "The text matched by matches_regex is longer than 64 KB; the rule is false.")
        let longPattern = JSONValue.string(String(repeating: "a", count: 513))
        #expect(try !ConditionOperators.matches("a", pattern: longPattern))
        #expect(ConditionOperators.regexLimitWarning("a", pattern: longPattern)
            == "The matches_regex pattern is longer than 512 characters; the rule is false.")
        #expect(ConditionOperators.regexLimitWarning("a", pattern: "a") == nil)
        #expect(try ConditionOperators.matches(.string(String(repeating: "a", count: 64 * 1024)), pattern: "^a+$"))
    }

    @Test("An over-limit regex rule reports a warning in the rule's output")
    func regexWarningInOutput() async throws {
        let input = ExecutorInput.make(.condition, [
            "rules": [["left": "{{ trigger.text }}", "operator": "matches_regex", "right": "a"]],
        ], context: ["trigger": ["text": .string(String(repeating: "a", count: 70 * 1024))]])
        let result = try await ConditionExecutor().execute(input)
        #expect(result.port == .false)
        let rule = try #require(result.output["rules"]?.arrayValue?.first?.objectValue)
        #expect(rule["passed"] == false)
        #expect(rule["warning"] == "The text matched by matches_regex is longer than 64 KB; the rule is false.")
    }

    @Test("Templates render typed, literals are D-17 typed; match all routes to true")
    func matchAll() async throws {
        let input = ExecutorInput.make(.condition, [
            "match": "all",
            "rules": [
                ["left": "{{ trigger.value }}", "operator": ">=", "right": "70"],
                ["left": "{{ trigger.room }}", "operator": "==", "right": "\"Living\""],
                ["left": "{{ trigger.missing }}", "operator": "is_null"],
            ],
        ], context: ["trigger": ["value": 75, "room": "Living"]])
        let result = try await ConditionExecutor().execute(input)
        #expect(result.port == .true)
        #expect(result.output == [
            "result": true,
            "rules": [
                ["left_value": 75, "right_value": 70, "passed": true],
                ["left_value": "Living", "right_value": "Living", "passed": true],
                ["left_value": .null, "right_value": .null, "passed": true],
            ],
        ])
    }

    @Test("match all with one failing rule is false; match any with one passing rule is true")
    func matchModes() async throws {
        let rules: JSONValue = [
            ["left": "1", "operator": "==", "right": "1"],
            ["left": "1", "operator": "==", "right": "2"],
        ]
        let all = try await ConditionExecutor().execute(ExecutorInput.make(.condition, ["rules": rules]))
        #expect(all.port == .false)
        #expect(all.output["result"] == false)
        let any = try await ConditionExecutor().execute(ExecutorInput.make(
            .condition,
            ["match": "any", "rules": rules]
        ))
        #expect(any.port == .true)
    }

    @Test("A templated regex pattern that does not compile throws invalid_regex from the executor")
    func templatedRegex() async throws {
        let input = ExecutorInput.make(.condition, [
            "rules": [["left": "abc", "operator": "matches_regex", "right": "{{ trigger.pattern }}"]],
        ], context: ["trigger": ["pattern": "["]])
        await #expect(throws: ActionError.self) { try await ConditionExecutor().execute(input) }
    }

    @Test("A config with no rules is invalid_config")
    func invalidConfig() async throws {
        do {
            _ = try await ConditionExecutor().execute(ExecutorInput.make(.condition, [:]))
            Issue.record("expected invalid_config")
        } catch let error as ActionError {
            #expect(error.code == "invalid_config")
            #expect(error.message.hasPrefix("The Condition config is invalid: rules"))
        }
    }

    @Test("A template error in a rule propagates as TemplateError")
    func templateError() async throws {
        let input = ExecutorInput.make(.condition, ["rules": [["left": "{{ 1 / 0 }}", "operator": "is_null"]]])
        await #expect(throws: TemplateError.self) { try await ConditionExecutor().execute(input) }
    }
}
