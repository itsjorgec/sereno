// ThresholdTemplateTests — the `{{ }}` button on the Device Event trigger's Threshold and Value (owner decision
// 2026-11-05, the "Set to" button of D-91 on the rows of D-92): which conditions offer it, the swap rules both
// ways, a stored template kept untouched, the one capability rule (`CapabilityChoice`), the sentence under the
// group, nothing rendered, one undo step per swap, and the button's spoken state.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@MainActor
@Suite("Inspector — a template in the trigger's threshold")
struct ThresholdTemplateTests {
    /// The single-value number conditions: the four thresholds and "becomes exactly".
    static let single = ["crosses_above", "crosses_below", "greater_than", "less_than", "equals"]

    private func config(_ capability: String, _ condition: String, _ value: JSONValue? = nil) -> [String: JSONValue] {
        var config: [String: JSONValue] = [
            "device_id": "homekit:C:1", "capability": .string(capability), "condition": .string(condition),
        ]
        config["value"] = value
        return config
    }

    private func form(_ capability: String, _ condition: String, _ value: JSONValue? = nil) -> DeviceConditionForm {
        DeviceConditionForm(config: config(capability, condition, value))
    }

    private func valueRow(_ config: [String: JSONValue]) throws -> FieldSchema {
        try #require(ActionSchemas.visibleFields(for: .deviceEvent, config: config).first { $0.key == "value" })
    }

    // MARK: - Where the button is

    @Test("the button is on Threshold and Value for numbers, not on Range, text values or folded choices")
    func offeredWhere() throws {
        for condition in Self.single {
            #expect(form("humidity", condition).offersTemplate, "humidity \(condition)")
            #expect(form("custom(abc)", condition).offersTemplate == (condition != "equals"), "other \(condition)")
            let row = try valueRow(config("humidity", condition, 60))
            #expect(InspectorFieldRow.wiring(of: row, in: config("humidity", condition, 60)) == .numberOrTemplate)
        }
        #expect(!form("humidity", "between").offersTemplate, "a bound cannot hold a template of its own")
        #expect(!form("humidity", "changed").offersTemplate)
        #expect(!form("motion", "equals", true).offersTemplate, "the value is folded into the choice")
        #expect(!form("button", "equals", "pressed").offersTemplate, "typed as it is, already takes a template")
        let range = try valueRow(config("humidity", "between", [40, 60]))
        #expect(InspectorFieldRow.wiring(of: range, in: config("humidity", "between", [40, 60])) == .numberPair)
        let debounce = try #require(ActionSchemas.deviceEventFields(for: config("humidity", "greater_than"))
            .first { $0.key == "debounce_ms" })
        #expect(InspectorFieldRow.wiring(of: debounce, in: [:]) == .standard, "other number rows have no button")
    }

    @Test("the engine accepts a template in every single-value condition, and a pair or one string for between")
    func engineAccepts() {
        for condition in Self.single {
            let action = Action(
                slug: "t", type: .deviceEvent, name: "T", config: config("humidity", condition, "{{ 50 + 10 }}")
            )
            #expect(ActionConfigs.issues(for: action).isEmpty, "\(condition)")
        }
        let perBound = Action(
            slug: "t", type: .deviceEvent, name: "T", config: config("humidity", "between", ["{{ low }}", 60])
        )
        #expect(!ActionConfigs.issues(for: perBound).isEmpty, "a template per bound is not a stored format")
    }

    // MARK: - The swap, both ways

    @Test("switching to the template keeps the number as its text; typing writes typed literals")
    func intoTemplate() throws {
        for condition in Self.single {
            let stored = config("humidity", condition, 60)
            let row = try valueRow(stored)
            #expect(InspectorFieldCoding.text(row, in: stored) == "60", "\(condition)")
            #expect(InspectorFieldCoding.edits(forText: "{{ 50 + 10 }}", field: row)["value"] == .some("{{ 50 + 10 }}"))
            #expect(InspectorFieldCoding.edits(forText: "65", field: row)["value"] == .some(65), "still a number")
            #expect(InspectorFieldCoding.edits(forText: "", field: row)["value"] == .some(nil))
        }
    }

    @Test("switching back keeps a number the capability accepts, else the number before, else empties the field")
    func outOfTemplate() {
        for condition in Self.single {
            let humid = form("humidity", condition, "{{ x }}")
            #expect(humid.leavingTemplate(current: 55, remembered: 40) == 55, "\(condition)")
            #expect(humid.leavingTemplate(current: "{{ x }}", remembered: 40) == 40)
            #expect(humid.leavingTemplate(current: "{{ x }}", remembered: nil) == nil)
            #expect(humid.leavingTemplate(current: 140, remembered: nil) == nil, "outside 0 to 100%")
            #expect(humid.leavingTemplate(current: "abc", remembered: "{{ y }}") == nil)
            #expect(humid.leavingTemplate(current: nil, remembered: 60) == 60)
            let temperature = form("temperature", condition, "{{ x }}")
            #expect(temperature.leavingTemplate(current: -5, remembered: nil) == -5)
        }
        let other = form("custom(abc)", "crosses_above", "{{ x }}")
        #expect(other.leavingTemplate(current: 12345, remembered: nil) == 12345, "no bounds known")
    }

    @Test("the template field shows for the button, a template or older text; the number field otherwise")
    func showsTemplate() {
        #expect(DeviceConditionForm.showsTemplate(60, prefersTemplate: true))
        #expect(DeviceConditionForm.showsTemplate(nil, prefersTemplate: true))
        #expect(DeviceConditionForm.showsTemplate("{{ x }}", prefersTemplate: false))
        #expect(DeviceConditionForm.showsTemplate(true, prefersTemplate: false), "an odd older value is not hidden")
        #expect(!DeviceConditionForm.showsTemplate(60, prefersTemplate: false))
    }

    // MARK: - The row's {{ }} state follows the capability

    @Test("a capability change resets the {{ }} state: a number shows its number field, nothing old is restored")
    func templateStatePerCapability() {
        var memory = ThresholdTemplateMemory()
        let humid = config("humidity", "greater_than", 60)
        let humidKey = ThresholdTemplateMemory.Key(config: humid)
        memory.enterTemplate(remembering: 60, for: humidKey)
        #expect(memory.prefersTemplate(for: humidKey))
        // CapabilityChoice keeps 60 (Temperature accepts it); the row is now Temperature's.
        let warm = config("temperature", "greater_than", 60)
        let warmKey = ThresholdTemplateMemory.Key(config: warm)
        #expect(!memory.prefersTemplate(for: warmKey), "the template field does not carry over")
        #expect(!DeviceConditionForm.showsTemplate(60, prefersTemplate: memory.prefersTemplate(for: warmKey)))
        // A template typed under Humidity, kept by CapabilityChoice, then `{{ }}` off under Temperature.
        let templated = config("temperature", "greater_than", "{{ x }}")
        #expect(
            memory.leaving(current: "{{ x }}", form: DeviceConditionForm(config: templated), for: warmKey) == nil,
            "60 % is not brought back as 60 °C: the field empties"
        )
        #expect(
            memory.leaving(current: "{{ x }}", form: form("humidity", "greater_than", "{{ x }}"), for: humidKey)
                == 60,
            "on the capability it was remembered for, it comes back"
        )
    }

    @Test("a remembered number comes back only if the current capability and its range accept it")
    func rememberedMustFit() {
        var memory = ThresholdTemplateMemory()
        let key = ThresholdTemplateMemory.Key(config: config("humidity", "greater_than", 140))
        memory.enterTemplate(remembering: 140, for: key)
        #expect(memory.leaving(current: "{{ x }}", form: form("humidity", "greater_than", "{{ x }}"), for: key) == nil)
    }

    @Test("a new threshold condition keeps the state; leaving the conditions with the button resets it")
    func templateStatePerCondition() {
        var memory = ThresholdTemplateMemory()
        let above = ThresholdTemplateMemory.Key(config: config("humidity", "greater_than", 60))
        memory.enterTemplate(remembering: 60, for: above)
        let below = ThresholdTemplateMemory.Key(config: config("humidity", "less_than", 60))
        #expect(below == above, "same capability, same unit: the number still means the same")
        #expect(memory.prefersTemplate(for: below))
        let between = ThresholdTemplateMemory.Key(config: config("humidity", "between", [40, 60]))
        #expect(between != above)
        memory.keepTemplate(for: between)
        #expect(!memory.prefersTemplate(for: above) && memory.remembered(for: above) == nil)
        memory.leaveTemplate(for: above)
        #expect(!memory.prefersTemplate(for: above))
    }

    // MARK: - A stored template

    @Test("a stored template round-trips untouched through the form, for every single-value condition")
    func roundTrip() throws {
        for condition in Self.single {
            let template = "{{ 30 * 2 }}"
            let stored = config("humidity", condition, .string(template))
            let row = try valueRow(stored)
            #expect(row.help == nil, "the sentence takes the help line's place")
            let text = InspectorFieldCoding.text(row, in: stored)
            #expect(text == template)
            var next = stored
            InspectorFieldCoding.apply(InspectorFieldCoding.edits(forText: text, field: row), to: &next)
            #expect(next == stored, "\(condition)")
            #expect(!DeviceEventValueStyle.current(remembered: nil, action: ActionID(), config: stored).asText)
            #expect(form("humidity", condition, .string(template)).warning == nil, "no \u{201C}does not fit\u{201D}")
        }
    }

    // MARK: - The one capability rule

    @Test("a capability or condition change keeps a template; a condition that no longer fits clears it")
    func capabilityRule() {
        let templated = config("humidity", "crosses_above", "{{ 50 + 10 }}")
        #expect(
            CapabilityChoice.edits(choosing: "temperature", in: templated, type: .deviceEvent)
                == ["capability": "temperature"],
            "a template is kept"
        )
        #expect(CapabilityChoice.edits(choosing: "custom(abc)", in: templated, type: .deviceEvent)
            == ["capability": "custom(abc)"])
        #expect(CapabilityChoice.edits(choosing: "motion", in: templated, type: .deviceEvent) == [
            "capability": "motion", "condition": "changed", "value": InspectorFieldCoding.removal,
        ], "the condition does not fit Motion: it resets and its value goes")
        let humid = DeviceConditionForm(config: templated)
        #expect(humid.edits(choosing: "greater_than") == ["condition": "greater_than"], "kept on a new condition")
        #expect(humid.edits(choosing: "changed")["value"] == .some(InspectorFieldCoding.removal))
        let literal = config("humidity", "crosses_above", "abc")
        #expect(CapabilityChoice.edits(choosing: "temperature", in: literal, type: .deviceEvent) == [
            "capability": "temperature", "value": InspectorFieldCoding.removal,
        ], "an unsuitable literal is cleared")
    }

    // MARK: - The sentence and the line under the field

    @Test("the sentence reads the template as written and has no \u{201C}now\u{201D} clause")
    func summary() {
        let above = form("humidity", "greater_than", "{{ limits.humidity }}")
        #expect(above.summary(subject: .device("Bathroom Climate"), now: 48)
            == "Starts the Flow on every change that leaves the humidity above {{ limits.humidity }}.")
        #expect(form("humidity", "crosses_above", "{{ x }}").summary(subject: .unnamed, now: 48)
            == "Starts the Flow once each time the humidity goes from {{ x }} or less to more than {{ x }}.")
        #expect(form("co2", "equals", "{{ x }}").summary(subject: .unnamed, now: 800)
            == "Starts the Flow each time the CO\u{2082} becomes exactly {{ x }}.")
        #expect(form("humidity", "greater_than", "abc").summary(subject: .unnamed) == nil, "text is not a number")
        #expect(
            form("humidity", "greater_than", 60).summary(subject: .unnamed, now: 48)?
                .hasSuffix("It is below that now.") == true,
            "a number still says where the reading is"
        )
    }

    @Test("nothing is rendered: a credential reference reads as written, never as a value")
    func nothingRendered() {
        let secret = form("humidity", "greater_than", "{{ credentials.api_key }}")
        #expect(secret.summary(subject: .unnamed, now: 48)
            == "Starts the Flow on every change that leaves the humidity above {{ credentials.api_key }}.")
        #expect(!secret.templateLine.contains("•••"))
        #expect(InspectorFieldCoding.conditionSummary(
            config: config("humidity", "greater_than", "{{ credentials.api_key }}"), device: nil
        )?.contains("{{ credentials.api_key }}") == true)
    }

    @Test("under the template: what it must produce, and that it is worked out before any event")
    func templateLine() {
        #expect(form("humidity", "greater_than", "{{ x }}").templateLine.hasPrefix(
            "Must produce a number from 0 to 100. It is worked out once, when Sereno starts watching the device"
        ))
        #expect(form("temperature", "less_than", "{{ x }}").templateLine.hasPrefix("Must produce a number. "))
        #expect(form("custom(abc)", "crosses_above", "{{ x }}").templateLine.contains("{{ trigger.value }} is empty"))
    }

    // MARK: - Undo

    @Test("switching to the template writes nothing; switching back is one undo step")
    func undo() throws {
        let before = config("humidity", "greater_than", "{{ 50 + 10 }}")
        let action = Action(slug: "step", type: .deviceEvent, name: "Step", config: before)
        let document = try UITest.document(Flow(slug: "probe", name: "Probe", actions: [action]))
        let stored = document.action(id: action.id)?.config ?? [:]
        let form = DeviceConditionForm(config: stored)
        // What the row does on `{{ }}` when the template field shows: one setConfig of the value it keeps.
        let kept: JSONValue? = form.leavingTemplate(current: stored["value"], remembered: 40)
        document.setConfig(action.id, field: "value", ["value": kept])
        #expect(document.action(id: action.id)?.config["value"] == 40)
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.action(id: action.id)?.config == before)
        #expect(!document.canUndo, "switching to the template wrote nothing")
    }

    // MARK: - VoiceOver

    @Test("the button says what it does and whether the template is on")
    func spoken() {
        #expect(TemplateToggleButton.title(isOn: false) == "Use a template")
        #expect(TemplateToggleButton.title(isOn: true) == "Use a value")
        #expect(TemplateToggleButton.spokenState(isOn: true) == "template on")
        #expect(TemplateToggleButton.spokenState(isOn: false) == "template off")
    }
}
