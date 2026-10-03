// RulesModelTests — rule rows and the live "Against the sample event" verdicts (DESIGN §8, D-16, D-17).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector — rules editor")
struct RulesModelTests {
    static let sample: [String: JSONValue] = ["trigger": ["value": 72, "level": "60", "state": "on"]]

    static func config(_ rules: [RuleRow], match: String = "all") -> [String: JSONValue] {
        ["rules": RulesModel.value(of: rules), "match": .string(match)]
    }

    @Test("rows round-trip; is_null drops the hidden right side (D-16)")
    func roundTrip() {
        let rows = [RuleRow(left: "{{ trigger.value }}", operator: ">", right: "60")]
        #expect(RulesModel.rows(from: RulesModel.value(of: rows)) == rows)
        let nullRow = RuleRow(left: "{{ trigger.x }}", operator: "is_null", right: "ignored")
        #expect(!nullRow.showsRightSide)
        #expect(RulesModel.value(of: [nullRow])[0]?["right"] == nil)
    }

    @Test("add, remove and move rows")
    func edits() {
        let first = RuleRow(left: "a")
        let second = RuleRow(left: "b")
        #expect(RulesModel.adding(to: [first]) == [first, RuleRow()])
        #expect(RulesModel.removing(0, from: [first, second]) == [second])
        #expect(RulesModel.moving(1, by: -1, in: [first, second]) == [second, first])
        #expect(RulesModel.moving(0, by: -1, in: [first, second]) == [first, second])
    }

    @Test("a rule over the sample passes or fails with the engine's operators")
    func verdicts() async {
        let passing = RuleRow(left: "{{ trigger.value }}", operator: ">", right: "60")
        let failing = RuleRow(left: "{{ trigger.value }}", operator: "<", right: "60")
        let all = await RulesModel.verdict(config: Self.config([passing, failing]), context: Self.sample)
        #expect(all.rules == [true, false])
        #expect(all.result == false)
        #expect(all.summary == "Against the sample event: fails")
        let any = await RulesModel.verdict(config: Self.config([passing, failing], match: "any"), context: Self.sample)
        #expect(any.result == true)
        #expect(any.summary == "Against the sample event: passes")
    }

    @Test("== is loose across number and numeric string (D-17)")
    func looseEquality() async {
        let rule = RuleRow(left: "{{ trigger.level }}", operator: "==", right: "60")
        let verdict = await RulesModel.verdict(config: Self.config([rule]), context: Self.sample)
        #expect(verdict.result == true)
    }

    @Test("is_null passes for a missing path; an empty left side is incomplete")
    func nullAndIncomplete() async {
        let missing = RuleRow(left: "{{ trigger.nope }}", operator: "is_null", right: "")
        #expect(await RulesModel.verdict(config: Self.config([missing]), context: Self.sample).result == true)
        let empty = await RulesModel.verdict(config: Self.config([RuleRow()]), context: Self.sample)
        #expect(empty.rules == [nil])
        #expect(empty.result == nil)
        #expect(empty.summary == "Against the sample event: some rules are incomplete")
        #expect(await RulesModel.verdict(config: [:], context: Self.sample).summary
            == "Add a rule to evaluate against the sample event.")
    }
}
