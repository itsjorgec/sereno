// DeviceConditionTests — "Fires when" by kind of capability (D-92, mockup 06 `condition`): the offered conditions
// and their words, the value row, the coding of folded values and of "between", a stored condition that does not
// fit, the summary line, "Only if changed" on a button and the one wording source shared with the canvas.

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowUI
import Foundation
import Testing

@Suite("Inspector — Fires when by kind of capability (D-92)")
struct DeviceConditionTests {
    private func config(_ capability: String?, _ condition: String? = nil, _ value: JSONValue? = nil)
        -> [String: JSONValue]
    {
        var config: [String: JSONValue] = ["device_id": "homekit:a:b"]
        config["capability"] = capability.map(JSONValue.string)
        config["condition"] = condition.map(JSONValue.string)
        config["value"] = value
        return config
    }

    private func titles(_ config: [String: JSONValue]) -> [String] {
        DeviceConditionForm(config: config).choices.map(\.title)
    }

    private func rows(_ config: [String: JSONValue]) -> [FieldSchema] {
        ActionSchemas.visibleFields(for: .deviceEvent, config: config)
    }

    private func row(_ key: String, _ config: [String: JSONValue]) throws -> FieldSchema {
        try #require(rows(config).first { $0.key == key })
    }

    /// The config after choosing `id` in "Fires when", as the inspector row writes it.
    private func choosing(_ id: String, in config: [String: JSONValue]) throws -> [String: JSONValue] {
        let field = try row("condition", config)
        #expect(field.kind.hasOption(value: id), "\(id) is not offered")
        var next = config
        InspectorFieldCoding.apply(InspectorFieldCoding.edits(forText: id, field: field), to: &next)
        return next
    }

    // MARK: - Offered conditions per kind

    @Test("on or off: any change and the capability's two words, as segments")
    func onOff() {
        #expect(titles(config("motion")) == ["Any change", "Motion", "Clear"])
        #expect(titles(config("on_off")) == ["Any change", "On", "Off"])
        #expect(titles(config("leak")) == ["Any change", "Leak", "Dry"])
        #expect(titles(config("occupancy")) == ["Any change", "Occupied", "Vacant"])
        #expect(DeviceConditionKind(.motion).usesSegments)
    }

    @Test("named states: segments for two, a popup of \u{201C}It becomes …\u{201D} for more")
    func states() {
        #expect(titles(config("contact")) == ["Any change", "Open", "Closed"])
        #expect(DeviceConditionKind(.contact).usesSegments)
        #expect(titles(config("lock")) == [
            "It changes", "It becomes Secured", "It becomes Unsecured", "It becomes Jammed", "It becomes Unknown",
        ])
        #expect(!DeviceConditionKind(.lock).usesSegments)
    }

    @Test("numbers: the seven conditions in the mockup's order and words, with how often each fires")
    func numbers() {
        let form = DeviceConditionForm(config: config("humidity"))
        #expect(form.choices.map(\.title) == [
            "It changes", "It rises above", "It drops below", "It is above", "It is below", "It is between",
            "It becomes exactly",
        ])
        #expect(form.choices.map(\.id) == [
            "changed", "crosses_above", "crosses_below", "greater_than", "less_than", "between", "equals",
        ])
        #expect(form.choices[1].detail == "once, on the way up")
        #expect(form.choices[3].detail == "every change while above")
    }

    @Test("color: it changes only")
    func color() {
        #expect(titles(config("color_hsb")) == ["It changes"])
    }

    @Test("button: it is pressed, each press type, or it sends exactly a typed value")
    func button() {
        #expect(titles(config("button")) == [
            "It is pressed", "Single press", "Double press", "Long press", "It sends exactly",
        ])
    }

    @Test("an Other characteristic: all seven, the value typed as it is")
    func other() {
        #expect(titles(config("custom(1B1515F2-0000)")).count == 7)
        #expect(DeviceConditionForm(config: config("custom(1B1515F2-0000)")).kind == .other)
    }

    @Test("before a capability is chosen: it changes only, and the line says why")
    func unchosen() throws {
        #expect(titles(config(nil)) == ["It changes"])
        #expect(try row("condition", config(nil)).help == "Choose a capability to see the conditions that fit it.")
    }

    @Test("Any device gets the same list as one device: a capability's kind does not depend on the device")
    func anyDevice() {
        var any = config("humidity")
        any["device_id"] = "any"
        #expect(titles(any) == titles(config("humidity")))
    }

    // MARK: - Value rows

    @Test("the value row fits the kind: none, Threshold or Value with the unit and range, Range, or text")
    func valueRows() throws {
        #expect(!rows(config("motion", "equals", true)).map(\.key).contains("value"))
        #expect(!rows(config("humidity")).map(\.key).contains("value"))

        let threshold = try row("value", config("brightness", "crosses_above", 40))
        #expect(threshold.label == "Threshold")
        #expect(threshold.kind == .number(unit: "%"))
        #expect(threshold.range == NumberRange(minimum: 0, maximum: 100))

        let humidity = try row("value", config("humidity", "greater_than"))
        #expect(humidity.range == NumberRange(minimum: 0, maximum: 100))
        #expect(try row("value", config("temperature", "less_than")).kind == .number(unit: "°C"))

        let exactly = try row("value", config("co2", "equals", 800))
        #expect(exactly.label == "Value")
        #expect(exactly.kind == .number(unit: "ppm"))

        let range = try row("value", config("humidity", "between", [40, 60]))
        #expect(range.label == "Range")
        #expect(range.coding == .numberPair)

        let sends = try row("value", config("button", "equals", "pressed"))
        #expect(sends.kind == .text)
        #expect(sends.coding == .typedLiteral)

        let other = try row("value", config("custom(abc)", "crosses_above", 50))
        #expect(other.kind == .number(unit: nil))
    }

    @Test("a threshold that holds a template from an older Flow is shown in the template field, not hidden")
    func templateThreshold() throws {
        let stored = config("humidity", "greater_than", "{{ trigger.value }}")
        let value = try row("value", stored)
        #expect(value.kind == .number(unit: "%"))
        #expect(value.isTemplateCapable)
        #expect(DeviceConditionForm.showsTemplate(stored["value"], prefersTemplate: false))
        #expect(InspectorFieldCoding.text(value, in: stored) == "{{ trigger.value }}")
    }

    // MARK: - Coding

    @Test("folded choices store equals and the value; the row reads them back")
    func foldedCoding() throws {
        let motion = try choosing("equals false", in: config("motion"))
        #expect(motion["condition"] == "equals")
        #expect(motion["value"] == false)
        #expect(try InspectorFieldCoding.text(row("condition", motion), in: motion) == "equals false")

        let lock = try choosing("equals unsecured", in: config("lock"))
        #expect(lock["value"] == "unsecured")

        let press = try choosing("equals {\"press\": \"double\"}", in: config("button"))
        #expect(press["value"] == ["press": "double"])

        let back = try choosing("changed", in: motion)
        #expect(back["condition"] == "changed")
        #expect(back["value"] == nil)
    }

    @Test("switching between number conditions keeps a number, drops what no longer fits")
    func numberSwitching() throws {
        let rises = config("humidity", "crosses_above", 60)
        #expect(try choosing("greater_than", in: rises)["value"] == 60)
        #expect(try choosing("between", in: rises)["value"] == nil)
        let between = try choosing("between", in: rises)
        #expect(between["condition"] == "between")
    }

    @Test("between: \u{201C}40 to 60\u{201D} round-trips as [40, 60]; partial text is kept as typed")
    func pairCoding() throws {
        let field = try row("value", config("humidity", "between"))
        let edits = InspectorFieldCoding.edits(forText: "40 to 60", field: field)
        #expect(edits["value"] == .some([40, 60]))
        var stored = config("humidity", "between")
        InspectorFieldCoding.apply(edits, to: &stored)
        #expect(InspectorFieldCoding.text(field, in: stored) == "40 to 60")
        #expect(InspectorFieldCoding.pairValue("-5 to 12.5") == [-5, 12.5])
        #expect(InspectorFieldCoding.pairValue("[10, 20]") == [10, 20])
        #expect(InspectorFieldCoding.pairValue("40 to") == "40 to")
        #expect(InspectorFieldCoding.pairValue("40 to 60.") == "40 to 60.")
        #expect(InspectorFieldCoding.edits(forText: "", field: field)["value"] == .some(nil))
        let action = Action(slug: "t", type: .deviceEvent, name: "T", config: stored)
        #expect(ActionConfigs.issues(for: action).isEmpty)
    }

    // MARK: - A stored condition that does not fit

    @Test("greater_than on Motion is listed, marked and explained, and nothing is rewritten")
    func notFitting() throws {
        let stored = config("motion", "greater_than", 3)
        let form = DeviceConditionForm(config: stored)
        #expect(form.selected.id == "greater_than")
        #expect(!form.selected.fits)
        #expect(form.choices.last?.title == "It is above (does not fit)")
        #expect(form.warning?.contains("does not fit Motion, which is on or off") == true)
        let condition = try row("condition", stored)
        #expect(condition.help == nil, "the control explains it under the popup, once")
        #expect(InspectorFieldRow.wiring(of: condition, in: stored) == .conditionChoice)
        #expect(InspectorFieldCoding.text(condition, in: stored) == "greater_than")
        let value = try row("value", stored)
        #expect(InspectorFieldCoding.text(value, in: stored) == "3")
        #expect(try choosing("greater_than", in: stored) == stored)
        #expect(form.summary(subject: .unnamed) == nil)
    }

    @Test("a folded value that is not one of the states is shown as it is")
    func notFittingState() throws {
        let stored = config("contact", "equals", "ajar")
        let form = DeviceConditionForm(config: stored)
        #expect(!form.selected.fits)
        #expect(form.selected.title == "It becomes Ajar (does not fit)")
        #expect(try InspectorFieldCoding.text(row("value", stored), in: stored) == "ajar")
    }

    @Test("a Flow with a condition that does not fit exports and imports unchanged")
    func notFittingRoundTrip() throws {
        let stored = config("motion", "greater_than", 3)
        let trigger = Action(slug: "motion", type: .deviceEvent, name: "Motion", config: stored)
        let flow = try Flow(slug: #require(Slug(rawValue: "probe")), name: "Probe", actions: [trigger])
        _ = rows(stored)
        let ref = try #require(Slug(rawValue: "hall"))
        let document = try FlowExporter.document(from: flow) { id in
            id == "homekit:a:b" ? (ref, FlowDocument.DeviceRef(type: "sensor", capabilities: ["motion"], hint: "Hall"))
                : nil
        }
        let decoded = try FlowFormat.decode(FlowFormat.encode(document))
        let imported = try FlowImporter.flow(from: decoded, mapping: DeviceMapping(devices: [ref: "homekit:a:b"]))
        #expect(imported.actions.first?.config == stored)
    }

    // MARK: - Summary

    @Test("the summary says when the Flow starts, in the capability's words")
    func summaries() {
        func line(
            _ config: [String: JSONValue],
            _ subject: DeviceConditionForm.Subject = .unnamed,
            now: JSONValue? = nil
        ) -> String? {
            DeviceConditionForm(config: config).summary(subject: subject, now: now)
        }
        #expect(line(config("motion", "equals", true), .device("Entry Motion"))
            == "Starts the Flow when Entry Motion reports motion.")
        #expect(line(config("lock", "equals", "unsecured"), .device("Back Door"))
            == "Starts the Flow when Back Door becomes unsecured.")
        #expect(line(config("on_off", "equals", true), .device("Desk Lamp"))
            == "Starts the Flow when Desk Lamp turns on.")
        #expect(line(config("humidity", "crosses_above", 60), now: 48) == "Starts the Flow once each time the "
            + "humidity goes from 60% or less to more than 60%. It is below that now.")
        #expect(line(config("humidity", "between", [40, 60]), now: 50) == "Starts the Flow on every change that "
            + "leaves the humidity from 40% to 60%, ends included. It is in that range now.")
        #expect(line(config("humidity", "crosses_above", 70), .anyDevice) == "Starts the Flow once each time the "
            + "humidity of any device goes from 70% or less to more than 70%.")
        #expect(line(config("button"), .device("Button")) == "Starts the Flow on any press of Button.")
        #expect(line(config("button", "equals", ["press": "long"]), .device("Button"))
            == "Starts the Flow on every long press of Button.")
        #expect(line(config("humidity", "crosses_above")) == nil)
    }

    @Test("the summary sits under the last row of the group, as its own line, not the help line")
    func summaryPlacement() throws {
        let motion = config("motion", "equals", true)
        #expect(try row("condition", motion).summary == .deviceCondition)
        #expect(try row("condition", motion).help == nil)
        let humid = config("humidity", "crosses_above", 60)
        #expect(try row("condition", humid).summary == nil)
        #expect(try row("value", humid).summary == .deviceCondition)
        #expect(try row("value", humid).help == nil, "the sentence takes the help line's place")
        let missing = config("temperature", "crosses_above")
        #expect(
            try row("value", missing).help == "The line the new value is compared with. In °C.",
            "no sentence yet, so the help line says what to enter"
        )
        let other = config("custom(66)", "crosses_above", 50)
        #expect(try row("value", other).help?.hasPrefix("Sereno does not know what kind of value") == true)
    }

    @Test("the inspector and the canvas share one source of words and formatted values")
    func sameWordsAsCanvas() {
        let pairs: [(DeviceEventConfig.Condition, JSONValue)] = [
            (.crossesAbove, 60), (.crossesBelow, 30), (.greaterThan, 55), (.lessThan, 20),
        ]
        for (condition, value) in pairs {
            let stored = config("humidity", condition.rawValue, value)
            let canvas = CanvasSubtitles.summary(for: Action(slug: "a", type: .deviceEvent, name: "A", config: stored))
            let form = DeviceConditionForm(config: stored)
            let amount = DeviceConditionWording.valueText(value, capability: .humidity)
            #expect(canvas == "Humidity " + DeviceConditionWording.phrase(condition) + " " + amount)
            #expect(form.selected.title == "It " + DeviceConditionWording.phrase(condition))
            #expect(form.summary(subject: .unnamed)?.contains(amount) == true)
        }
        let between = config("humidity", "between", [40, 60])
        #expect(CanvasSubtitles.summary(for: Action(slug: "a", type: .deviceEvent, name: "A", config: between))
            == "Humidity " + DeviceConditionWording.between("40%", "60%"))
    }

    // MARK: - Only if changed, messages

    @Test("Only if changed stays, and on a button says it does not apply")
    func onlyIfChanged() throws {
        #expect(try row("only_if_changed", config("button")).help?.hasPrefix("Does not apply to a button") == true)
        #expect(try row("only_if_changed", config("motion")).help
            == "Ignores a report that repeats the current value.")
    }

    @Test("value messages read in product words")
    func messages() throws {
        func message(_ stored: [String: JSONValue]) throws -> String {
            let action = Action(slug: "t", type: .deviceEvent, name: "T", config: stored)
            let issue = try #require(ActionConfigs.issues(for: action).first { $0.field == "value" })
            let field = try row("value", stored)
            return InspectorFieldMessages.text(path: issue.field, message: issue.message, field: field)
        }
        #expect(try message(config("humidity", "between", "40 to"))
            == "Enter two numbers, low then high, such as 40 to 60.")
        #expect(try message(config("humidity", "between", [60, 40]))
            == "The first number must not be more than the second.")
        #expect(try message(config("humidity", "crosses_above")) == "Threshold is required.")
        #expect(try message(config("motion", "greater_than", "x")) == "Value must be a number.")
    }
}
