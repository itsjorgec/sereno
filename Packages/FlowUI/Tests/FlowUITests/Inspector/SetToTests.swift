// SetToTests — the Device Action's "Set to" row (D-91, mockup 06 `value`): the control per kind of capability, the
// stored value per kind (unchanged format), the `{{ }}` round trip, the lines under the row, the checks in product
// words, the slider's geometry and the live mark; and the wiring of "Fires when" (D-92): the controls chosen, the
// sentence with the device's real name and value now, a capability change, and the banner's "Threshold".

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowUI
import Foundation
import Testing

@Suite("Inspector — Set to by kind of capability (D-91)")
struct SetToTests {
    typealias Model = CapabilityValueModel

    private static let lights = Device(
        id: DeviceID(backend: "homekit", accessory: "L", service: "1"), backend: "homekit", name: "Dining Lights",
        room: "Dining Room", type: .light, capabilities: [.onOff, .brightness, .colorTemperature, .colorHSB],
        reachable: true, lastSeen: nil,
        state: ["on_off": true, "brightness": 75, "color_temperature": 2700, "color_hsb": ["h": 30, "s": 20, "b": 100]]
    )
    private static let climate = Device(
        id: DeviceID(backend: "homekit", accessory: "C", service: "1"), backend: "homekit", name: "Bathroom Climate",
        room: "Bathroom", type: .sensor, capabilities: [.humidity], reachable: true, lastSeen: nil,
        state: ["humidity": 48]
    )

    private func kind(_ editor: Model.Editor) -> String {
        switch editor {
        case let .segments(choices): "segments " + choices.map(\.title).joined(separator: "/")
        case let .number(unit, _, track): (track == nil ? "number " : "slider ") + (unit ?? "")
        case .choice: "popup"
        case .color: "color"
        case .text: "text"
        case .template: "template"
        }
    }

    // MARK: - The control per kind

    @Test("each capability gets the control the mockup draws for its kind", arguments: [
        ("on_off", "segments On/Off"),
        ("brightness", "slider %"),
        ("color_temperature", "slider K"),
        ("color_hsb", "color"),
        ("lock", "segments Secured/Unsecured"),
        ("target_position", "segments Open/Closed"),
        ("power_state", "segments On/Off"),
        ("current_position", "popup"),
        ("air_quality", "popup"),
        ("temperature", "number °C"),
        ("humidity", "slider %"),
        ("button", "text"),
        ("custom(66)", "text"),
    ])
    func controlPerKind(capability: String, expected: String) throws {
        let known = try #require(Capability(string: capability))
        #expect(kind(Model.valueEditor(for: known)) == expected)
    }

    @Test("the help line per kind, as the mockup words it")
    func helpLines() {
        func help(_ capability: Capability, mark: Bool = false) -> String? {
            Model.help(for: Model.valueEditor(for: capability), capability: capability, hasMark: mark)
        }
        #expect(help(.brightness, mark: true) == "From 0 to 100%. The mark on the track is where the device is now.")
        #expect(help(.brightness) == "From 0 to 100%.", "no mark, no word about it")
        #expect(help(.colorTemperature)?.hasPrefix("Lower is warmer. The slider runs from 2000 to 6500 K") == true)
        #expect(help(.colorHSB) == "Hue 0 to 360°, saturation and brightness 0 to 100%.")
        #expect(help(.lock) == "Jammed and Unknown are things a lock reports. They cannot be set.")
        #expect(help(.onOff) == nil && help(.targetPosition) == nil)
    }

    @Test("help names the one state a device reports but cannot take, and a heater-cooler's Off (D-113)")
    func helpLinesForNewSubsets() {
        func help(_ capability: Capability, on type: DeviceType? = nil) -> String? {
            Model.help(for: Model.valueEditor(for: capability, on: type), capability: capability, on: type)
        }
        #expect(help(.securitySystem) == "Triggered is something a security system reports. It cannot be set.")
        #expect(help(.thermostatMode) == nil, "a thermostat can take every mode")
        #expect(help(.thermostatMode, on: .heaterCooler) ==
            "This device has no Off mode. To turn it off, use On / off.")
        #expect(help(.lock, on: .lock) == "Jammed and Unknown are things a lock reports. They cannot be set.")
        #expect(help(.fanMode) == nil && help(.humidifierMode) == nil)
        #expect(help(.targetTemperature) == "From 10 to 38 °C.")
    }

    @Test("a stored state the device cannot take says so; accepts follows the device's subset (ADR 0034 §5)")
    func problemsForNewSubsets() {
        func problem(_ value: JSONValue, _ capability: Capability, on type: DeviceType? = nil) -> String? {
            Model.problem(value, editor: Model.valueEditor(for: capability, on: type), capability: capability, on: type)
        }
        #expect(problem("triggered", .securitySystem)
            == "Triggered cannot be set. Choose Home, Away, Night or Off.")
        #expect(problem("away", .securitySystem) == nil)
        #expect(problem("off", .thermostatMode) == nil)
        #expect(problem("off", .thermostatMode, on: .heaterCooler)
            == "Off cannot be set. Choose Heat, Cool or Auto, or use On / off.")
        #expect(problem(40, .targetTemperature) == "Enter a number from 10 to 38 °C.")
        #expect(!Model.accepts("triggered", for: .securitySystem))
        #expect(Model.accepts("off", for: .thermostatMode))
        #expect(!Model.accepts("off", for: .thermostatMode, on: .heaterCooler))
        #expect(Model.accepts(21.5, for: .targetTemperature) && !Model.accepts(5, for: .targetTemperature))
        #expect(Model
            .requirement(for: .securitySystem) == "Must produce one of \"home\", \"away\", \"night\" or \"off\".")
        #expect(Model.requirement(for: .thermostatMode, on: .heaterCooler)
            == "Must produce one of \"heat\", \"cool\" or \"auto\".")
    }

    @Test("a template that renders a report-only state is flagged as not accepted")
    func templateRenderingAReportOnlyState() {
        let line = Model.templateLine(
            capability: .securitySystem, text: "{{ trigger.value }}", samples: ["trigger": ["value": "triggered"]]
        )
        #expect(line.remark == ", which Security system does not accept")
        let heater = Model.templateLine(
            capability: .thermostatMode, text: "{{ trigger.value }}", samples: ["trigger": ["value": "off"]],
            on: .heaterCooler
        )
        #expect(heater.remark == ", which Thermostat mode does not accept")
        let thermostat = Model.templateLine(
            capability: .thermostatMode, text: "{{ trigger.value }}", samples: ["trigger": ["value": "off"]]
        )
        #expect(thermostat.remark == ", which is Off")
    }

    // MARK: - What is stored (unchanged format)

    @Test(
        "each kind stores what DeviceActionConfig reads, and a stored Flow opens and saves back unchanged",
        arguments: [
            ("on_off", JSONValue.bool(false)),
            ("brightness", JSONValue.number(40)),
            ("lock", JSONValue.string("unsecured")),
            ("target_position", JSONValue.string("open")),
            ("color_hsb", JSONValue.object(["h": 210, "s": 60, "b": 100])),
            ("brightness", JSONValue.string("{{ trigger.value }}")),
            ("on_off", JSONValue.string("{{ motion.value }}")),
        ]
    )
    func storedValues(capability: String, stored: JSONValue) throws {
        let config: [String: JSONValue] = [
            "device_id": "homekit:L:1", "capability": .string(capability), "value": stored,
        ]
        #expect(try #require(DeviceActionConfig(config: config)).value == stored)
        let field = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "value" })
        // What the row shows and writes back for the template editor is the same JSON.
        var next = config
        InspectorFieldCoding.apply(
            InspectorFieldCoding.edits(forText: InspectorFieldCoding.text(field, in: config), field: field), to: &next
        )
        #expect(next == config)
        // Export and import keep it as it is.
        let action = Action(slug: "set", type: .deviceAction, name: "Set", config: config)
        let flow = try Flow(slug: #require(Slug(rawValue: "probe")), name: "Probe", actions: [action])
        let ref = try #require(Slug(rawValue: "lights"))
        let document = try FlowExporter.document(from: flow) { id in
            id == "homekit:L:1" ? (ref, FlowDocument.DeviceRef(type: "light", capabilities: [capability], hint: "L"))
                : nil
        }
        let imported = try FlowImporter.flow(
            from: FlowFormat.decode(FlowFormat.encode(document)), mapping: DeviceMapping(devices: [ref: "homekit:L:1"])
        )
        #expect(imported.actions.first?.config == config)
        // A literal opens in its control, a template in the template editor.
        let known = try #require(Capability(string: capability))
        #expect((Model.editor(for: known, value: stored) == .template) == Model.isTemplate(stored))
    }

    @Test("a segment stores the capability's own value type")
    func segmentValues() {
        guard case let .segments(power) = Model.valueEditor(for: .onOff),
              case let .segments(lock) = Model.valueEditor(for: .lock)
        else {
            Issue.record("expected segments")
            return
        }
        #expect(power.map(\.value) == [true, false])
        #expect(lock.map(\.value) == ["secured", "unsecured"])
        #expect(power.map(\.id) == ["true", "false"])
    }

    // MARK: - {{ }} and back

    @Test("switching to a template and straight back keeps the stored value")
    func templateRoundTrip() {
        // Pressing {{ }} writes nothing; the value is still 40 when the control comes back.
        #expect(Model.leavingTemplate(current: 40, remembered: 40, capability: .brightness) == 40)
        // A template typed and then abandoned: the value from before the template comes back.
        #expect(Model.leavingTemplate(current: "{{ trigger.value }}", remembered: 40, capability: .brightness) == 40)
        #expect(Model.leavingTemplate(current: "{{ x }}", remembered: false, capability: .onOff) == false)
        // A template edited into a literal that fits is kept.
        #expect(Model.leavingTemplate(current: 55, remembered: 40, capability: .brightness) == 55)
        // Nothing usable before or now: the capability's starting value.
        #expect(Model.leavingTemplate(current: "{{ x }}", remembered: nil, capability: .lock) == "secured")
        #expect(Model.leavingTemplate(current: 300, remembered: nil, capability: .brightness) == 0)
        #expect(Model.editor(for: .brightness, value: 40, prefersTemplate: true) == .template)
        #expect(TemplateToggleButton.title(isOn: false) == "Use a template")
        #expect(TemplateToggleButton.title(isOn: true) == "Use a value")
    }

    @Test("under a template: what it must produce, and what it gives with the last event")
    func templateLines() {
        let samples: [String: JSONValue] = ["trigger": ["value": 60], "motion": ["value": true]]
        #expect(Model.templateLine(capability: .brightness, text: "{{ trigger.value }}", samples: samples).text
            == "Must produce a number from 0 to 100. With the last event it gives 60.")
        #expect(Model.templateLine(capability: .onOff, text: "{{ motion.value }}", samples: samples).text
            == "Must produce true or false. With the last event it gives true, which is On.")
        #expect(
            Model.templateLine(capability: .lock, text: "{{ x.y }}", samples: samples).text
                == "Must produce \"secured\" or \"unsecured\".",
            "no sample for x: no result"
        )
        #expect(Model.templateLine(capability: .onOff, text: "{{ trigger.value }}", samples: samples).text
            == "Must produce true or false. With the last event it gives 60, which On / off does not accept.")
        #expect(Model.templateLine(capability: .colorTemperature, text: "{{ trigger.value }}", samples: [:]).text
            == "Must produce a number of 0 or more.")
        #expect(Model.templateLine(capability: .colorHSB, text: "{{ a }}", samples: [:]).requirement
            .hasPrefix("Must produce a color"))
        let secret = Model.templateLine(
            capability: .brightness, text: "{{ credentials.token }}", samples: ["credentials": ["token": "•••"]]
        )
        #expect(secret.result == nil, "a credential is never rendered (ADR 0019)")
        let withSecret: [String: JSONValue] = ["trigger": ["value": 60, "key": "token"], "credentials": ["token": "s3"]]
        for text in [
            "{{ trigger.missing | default: credentials.token }}",
            "{{ trigger.value | default: credentials.token }}",
            "{{ credentials[\"token\"] }}",
            "{{ credentials[trigger.key] }}",
            "{{ trigger[credentials.token] }}",
        ] {
            let line = Model.templateLine(capability: .brightness, text: text, samples: withSecret)
            #expect(line.result == nil && line.fullResult == nil, "nothing rendered for \(text): \(line.text)")
        }
    }

    @Test("a long result is shortened in the middle under the template; VoiceOver hears it whole")
    func longResultElided() {
        let body = String(repeating: "abcdefghij", count: 50)
        let samples: [String: JSONValue] = ["fetch": ["body": .string(body)]]
        let line = Model.templateLine(capability: .brightness, text: "{{ fetch.body }}", samples: samples)
        let result = line.result ?? ""
        #expect(result.count == Model.resultLimit, "\(result.count)")
        #expect(result.contains("\u{2026}") && result.hasPrefix("abc"))
        #expect(line.spoken.contains(InspectorFieldCoding.literalText(.string(body))))
        let short = Model.templateLine(capability: .brightness, text: "{{ fetch.n }}", samples: ["fetch": ["n": 60]])
        #expect(short.result == "60" && short.fullResult == nil && short.spoken == short.text)
    }

    // MARK: - Checks in product words

    @Test("a stored value that does not fit says so in the capability's words")
    func problems() {
        func problem(_ value: JSONValue?, _ capability: Capability) -> String? {
            Model.problem(value, editor: Model.valueEditor(for: capability), capability: capability)
        }
        #expect(problem(120, .brightness) == "Enter a number from 0 to 100%.")
        #expect(problem(40, .brightness) == nil)
        #expect(problem(nil, .brightness) == nil, "missing is the engine's \u{201C}Set to is required.\u{201D}")
        #expect(problem(true, .brightness) == "\u{201C}true\u{201D} is not a number. Enter one.")
        #expect(problem("jammed", .lock) == "Jammed cannot be set. Choose Secured or Unsecured.")
        #expect(problem("ajar", .targetPosition) == "\u{201C}ajar\u{201D} is not Open or Closed. Choose one.")
        #expect(problem("on", .onOff) == "\u{201C}on\u{201D} is not On or Off. Choose one.")
        #expect(problem(["h": 400, "s": 10, "b": 10], .colorHSB) == "Enter a hue from 0 to 360°.")
        #expect(problem(5, .colorHSB) == "\u{201C}5\u{201D} is not a color. Choose one.")
        #expect(problem(-10, .colorTemperature) == "Enter a number of at least 0 K.")
        #expect(problem(9000, .colorTemperature) == nil, "the number field accepts what the slider does not reach")
    }

    // MARK: - The slider and the live mark

    @Test("the slider maps values to places and back in whole steps, and stays inside its frame")
    func sliderGeometry() {
        #expect(SliderGeometry.fraction(of: 75, in: 0 ... 100) == 0.75)
        #expect(SliderGeometry.fraction(of: 7000, in: 2000 ... 6500) == 1, "clamped")
        #expect(SliderGeometry.value(atFraction: 0.404, in: 0 ... 100) == 40)
        #expect(SliderGeometry.value(atFraction: -1, in: 0 ... 100) == 0)
        #expect(SliderGeometry.position(of: 0, width: 216, knob: 16) == 8)
        #expect(SliderGeometry.position(of: 1, width: 216, knob: 16) == 208)
        #expect(SliderGeometry.fraction(atX: 108, width: 216, knob: 16) == 0.5)
        #expect(SliderGeometry.increment(for: 2000 ... 6500) == 45)
        #expect(SliderGeometry.increment(for: 0 ... 100) == 1)
        #expect(Model.spoken(40, unit: "%") == "40%" && Model.spoken(4000, unit: "K") == "4000 K")
    }

    @Test("the mark reads the chosen device's value now, and is absent without one")
    func liveMark() {
        let brightness = Model.valueEditor(for: .brightness)
        #expect(Model.mark(Model.liveValue(of: .brightness, on: Self.lights), editor: brightness) == 75)
        #expect(Model.mark(Model.liveValue(of: .colorHSB, on: Self.lights), editor: .color) == 30, "the hue")
        var away = Self.lights
        away.reachable = false
        #expect(Model.liveValue(of: .brightness, on: away) == nil, "a last known value is not now")
        #expect(Model.liveValue(of: .brightness, on: nil) == nil)
        #expect(Model.liveValue(of: .lock, on: Self.lights) == nil, "it does not report one")
        #expect(Model.mark(75, editor: Model.valueEditor(for: .temperature)) == nil, "no slider, no mark")
        #expect(Model.mark(true, editor: Model.valueEditor(for: .onOff)) == nil)
        let one = InspectorFieldCoding.singleDevice(in: ["device_id": "homekit:L:1"], devices: [Self.lights])
        #expect(one == Self.lights)
        #expect(InspectorFieldCoding.singleDevice(
            in: ["device_ids": ["homekit:L:1", "homekit:C:1"]], devices: [Self.lights, Self.climate]
        ) == nil, "several devices have no single value")
        #expect(InspectorFieldCoding.singleDevice(in: ["device_id": "any"], devices: [Self.lights]) == nil)
    }
}

@Suite("Inspector — Fires when wired into the form (D-92)")
struct FiresWhenWiringTests {
    private static let climate = Device(
        id: DeviceID(backend: "homekit", accessory: "C", service: "1"), backend: "homekit", name: "Bathroom Climate",
        room: "Bathroom", type: .sensor, capabilities: [.humidity, .motion], reachable: true, lastSeen: nil,
        state: ["humidity": 48, "motion": false]
    )

    private func row(_ key: String, _ config: [String: JSONValue]) throws -> FieldSchema {
        try #require(ActionSchemas.visibleFields(for: .deviceEvent, config: config).first { $0.key == key })
    }

    @Test("Fires when is the condition control; Range is two number fields while it holds a pair")
    func controlsChosen() throws {
        let humid: [String: JSONValue] = ["device_id": "homekit:C:1", "capability": "humidity", "condition": "between"]
        #expect(try InspectorFieldRow.wiring(of: row("condition", humid), in: humid) == .conditionChoice)
        let range = try row("value", humid)
        #expect(InspectorFieldRow.wiring(of: range, in: humid) == .numberPair, "empty: the two fields")
        var pair = humid
        pair["value"] = [40, 60]
        #expect(InspectorFieldRow.wiring(of: range, in: pair) == .numberPair)
        pair["value"] = .array([.number(40), .null])
        #expect(InspectorFieldRow.wiring(of: range, in: pair) == .numberPair, "a side left empty")
        pair["value"] = "{{ low }} to 60"
        #expect(InspectorFieldRow.wiring(of: range, in: pair) == .standard, "an older template stays visible")
        #expect(try InspectorFieldRow.wiring(of: row("debounce_ms", humid), in: humid) == .standard)
        let action = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "value" })
        #expect(InspectorFieldRow.wiring(of: action, in: [:]) == .standard)
    }

    @Test("the two number fields write [low, high], null for an empty side, nothing when both are empty")
    func pairBinding() {
        let lowOnly = JSONValue.array([.number(40), .null])
        #expect(NumberPairControl.setting(0, to: 40, in: nil) == lowOnly)
        #expect(NumberPairControl.setting(1, to: 60, in: lowOnly) == .array([.number(40), .number(60)]))
        #expect(NumberPairControl.setting(0, to: nil, in: lowOnly) == JSONValue?.none)
        #expect(NumberPairControl.side(1, of: [40, 60]) == 60)
        #expect(NumberPairControl.side(0, of: "40 to 60") == nil)
        let action = Action(
            slug: "t", type: .deviceEvent, name: "T",
            config: ["device_id": "homekit:C:1", "capability": "humidity", "condition": "between", "value": [40, 60]]
        )
        #expect(ActionConfigs.issues(for: action).isEmpty, "what the fields write is what the engine reads")
    }

    @Test("choosing in Fires when writes the stored condition and folded value")
    func choiceBinding() throws {
        let motion: [String: JSONValue] = ["device_id": "homekit:C:1", "capability": "motion"]
        let field = try row("condition", motion)
        let form = DeviceConditionForm(config: motion)
        #expect(form.kind.usesSegments, "on/off kinds are segments")
        #expect(InspectorFieldCoding.text(field, in: motion) == "changed")
        var next = motion
        InspectorFieldCoding.apply(InspectorFieldCoding.edits(forText: "equals true", field: field), to: &next)
        #expect(next["condition"] == "equals" && next["value"] == true)
        #expect(InspectorFieldCoding.text(field, in: next) == "equals true")
    }

    @Test("the sentence names the device and says where its reading is now")
    func summaryWithNameAndLiveValue() {
        let humid: [String: JSONValue] = [
            "device_id": "homekit:C:1", "capability": "humidity", "condition": "crosses_above", "value": 60,
        ]
        #expect(InspectorFieldCoding.conditionSummary(config: humid, device: Self.climate)
            == "Starts the Flow once each time the humidity goes from 60% or less to more than 60%. "
            + "It is below that now.")
        let motion: [String: JSONValue] = [
            "device_id": "homekit:C:1", "capability": "motion", "condition": "equals", "value": true,
        ]
        #expect(InspectorFieldCoding.conditionSummary(config: motion, device: Self.climate)
            == "Starts the Flow when Bathroom Climate reports motion.")
        #expect(
            InspectorFieldCoding.conditionSummary(config: motion, device: nil)
                == "Starts the Flow when the device reports motion.",
            "not loaded yet"
        )
        var any = humid
        any["device_id"] = "any"
        #expect(InspectorFieldCoding.conditionSummary(config: any, device: nil)?
            .contains("the humidity of any device") == true)
        var away = Self.climate
        away.reachable = false
        #expect(
            InspectorFieldCoding.conditionSummary(config: humid, device: away)?.hasSuffix("than 60%.") == true,
            "no \u{201C}now\u{201D} from a last known value"
        )
    }

    @Test("a new capability keeps a condition that fits and resets one that does not")
    func capabilityChange() {
        let humid: [String: JSONValue] = [
            "device_id": "homekit:C:1", "capability": "humidity", "condition": "crosses_above", "value": 60,
        ]
        func choose(_ capability: String, _ config: [String: JSONValue]) -> [String: JSONValue?] {
            CapabilityChoice.edits(choosing: capability, in: config, type: .deviceEvent)
        }
        let reset: [String: JSONValue?] = ["condition": "changed", "value": InspectorFieldCoding.removal]
        #expect(choose("temperature", humid) == ["capability": "temperature"], "a number still fits")
        #expect(choose("motion", humid) == reset.merging(["capability": "motion"]) { own, _ in own })
        let motion: [String: JSONValue] = ["capability": "motion", "condition": "equals", "value": true]
        #expect(choose("occupancy", motion) == ["capability": "occupancy"], "true still folds")
        #expect(choose("lock", motion) == reset.merging(["capability": "lock"]) { own, _ in own })
        let stale: [String: JSONValue] = ["capability": "motion", "condition": "greater_than", "value": 3]
        #expect(choose("motion", stale) == ["capability": "motion"], "the same capability again rewrites nothing else")
    }

    @Test("the banner says Threshold or Range for a Device Event's value, from the row the form shows")
    func bannerLabel() throws {
        func banner(_ config: [String: JSONValue]) throws -> String {
            let action = Action(slug: "t", type: .deviceEvent, name: "T", config: config)
            let flow = try Flow(slug: #require(Slug(rawValue: "probe")), name: "Probe", actions: [action])
            let issue = try #require(flow.validate().first { $0.field == "value" })
            return InspectorProblems.fieldMessage(issue, type: .deviceEvent, config: config)
        }
        let base: [String: JSONValue] = ["device_id": "homekit:C:1", "capability": "humidity"]
        var threshold = base
        threshold["condition"] = "crosses_above"
        #expect(try banner(threshold) == "Threshold is required.")
        var range = base
        range["condition"] = "between"
        #expect(try banner(range) == "Range is required.")
        range["value"] = "40 to"
        #expect(try banner(range) == "Enter two numbers, low then high, such as 40 to 60.")
        let action = Action(slug: "t", type: .deviceAction, name: "T", config: ["device_id": "homekit:C:1"])
        let flow = try Flow(slug: #require(Slug(rawValue: "probe")), name: "Probe", actions: [action])
        let missing = try #require(flow.validate().first { $0.field == "value" })
        #expect(InspectorProblems.fieldMessage(missing, type: .deviceAction) == "Set to is required.")
    }
}
