// CapabilityValueFieldTests — the Device Action value control chosen by the capability's `valueKind`, and the JSON
// each editor writes against the engine's DeviceActionConfig (D-47, task 7b.4).

import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

@Suite("Controls — capability value field")
struct CapabilityValueFieldTests {
    typealias Model = CapabilityValueModel

    @Test("on/off kinds get two segments in the capability's words, not a switch (D-91)")
    func boolean() {
        #expect(Model.editor(for: .onOff, value: true)
            == .segments([.init(value: true, title: "On"), .init(value: false, title: "Off")]))
        #expect(Model.editor(for: .motion, value: nil)
            == .segments([.init(value: true, title: "Motion"), .init(value: false, title: "Clear")]))
    }

    @Test("numbers get a slider over the model's range, the unit and the accepted range")
    func number() {
        #expect(Model.editor(for: .brightness, value: 50)
            == .number(unit: "%", range: NumberRange(minimum: 0, maximum: 100), track: 0 ... 100))
        #expect(
            Model.editor(for: .colorTemperature, value: nil)
                == .number(unit: "K", range: .atLeast(0), track: 2000 ... 6500),
            "the mockup's span; the model has none"
        )
        #expect(Model.editor(for: .humidity, value: nil) == .number(unit: "%", range: nil, track: 0 ... 100))
        #expect(Model.editor(for: .temperature, value: nil) == .number(unit: "°C", range: nil, track: nil))
        #expect(Model.help(for: Model.editor(for: .brightness, value: 50), capability: .brightness)
            == "From 0 to 100%.")
    }

    @Test("two or three states are segments, a lock offers its commands only, longer lists are a popup")
    func enumeration() {
        guard case let .segments(lock) = Model.editor(for: .lock, value: "secured") else {
            Issue.record("expected segments")
            return
        }
        #expect(lock.map(\.value) == ["secured", "unsecured"])
        #expect(lock.map(\.title) == ["Secured", "Unsecured"])
        guard case let .segments(position) = Model.editor(for: .targetPosition, value: nil) else {
            Issue.record("expected segments")
            return
        }
        #expect(position.map(\.title) == ["Open", "Closed"])
        guard case let .choice(moving) = Model.editor(for: .currentPosition, value: nil) else {
            Issue.record("expected a popup for five states")
            return
        }
        #expect(moving.count == 5 && moving.allSatisfy { !$0.title.isEmpty })
    }

    @Test("colour gets H/S/B fields; events and vendor characteristics get text")
    func otherKinds() {
        #expect(Model.editor(for: .colorHSB, value: nil) == .color)
        #expect(Model.editor(for: .button, value: nil) == .text)
        #expect(Model.editor(for: .custom("0000ABCD"), value: nil) == .text)
        #expect(Model.help(for: .color, capability: .colorHSB) == "Hue 0 to 360°, saturation and brightness 0 to 100%.")
    }

    @Test("a template value, an unknown capability or the user's choice falls back to the template editor")
    func templateFallback() {
        #expect(Model.editor(for: .brightness, value: "{{ trigger.value }}") == .template)
        #expect(Model.editor(for: nil, value: 50) == .template)
        #expect(Model.editor(for: .brightness, value: 50, prefersTemplate: true) == .template)
        #expect(Model.editor(for: .brightness, value: "50") != .template, "a plain string is not a template")
        #expect(!Model.offersValueControl(for: nil))
        #expect(Model.offersValueControl(for: .onOff))
        #expect(Model.capability(in: ["capability": "color_hsb"]) == .colorHSB)
        #expect(Model.capability(in: ["capability": "warp_drive"]) == nil)
        #expect(Model.capability(in: [:]) == nil)
    }

    @Test("leaving the template editor starts from a valid value for the capability")
    func startingValues() {
        #expect(Model.startingValue(for: Model.valueEditor(for: .onOff)) == true)
        #expect(Model.startingValue(for: Model.valueEditor(for: .brightness)) == 0)
        #expect(Model.startingValue(for: Model.valueEditor(for: .lock)) == "secured")
        #expect(Model.startingValue(for: Model.valueEditor(for: .colorHSB)) == ["h": 0, "s": 0, "b": 100])
        #expect(Model.startingValue(for: Model.valueEditor(for: .temperature)) == nil)
        #expect(Model.startingValue(for: .text) == nil)
        #expect(
            Model.startingValue(for: Model.valueEditor(for: .colorTemperature)) == 2000,
            "the track's low end, not 0 K"
        )
        #expect(Model.leavingTemplate(current: "{{ x }}", remembered: nil, capability: .colorTemperature) == 2000)
        #expect(Model.startingValue(for: .number(unit: nil, range: NumberRange(minimum: 5), track: nil)) == 5)
        for capability in Capability.standard where capability.isWritable {
            if let start = Model.startingValue(for: Model.valueEditor(for: capability)) {
                #expect(capability.validate(start), "\(capability.stringValue)")
            }
        }
    }

    @Test("colour components read and replace one at a time")
    func colorCoding() {
        let value: JSONValue = ["h": 210, "s": 80, "b": 100]
        #expect(Model.components.map { Model.component($0.key, of: value) } == [210, 80, 100])
        #expect(Model.component("h", of: nil) == nil)
        #expect(Model.replacing("s", with: 40, in: value) == ["h": 210, "s": 40, "b": 100])
        #expect(Model.replacing("h", with: 30, in: nil) == ["h": 30, "s": 0, "b": 100])
        #expect(Model.replacing("b", with: nil, in: value) == ["h": 210, "s": 80, "b": 0])
    }

    @Test("each editor writes the JSON type DeviceActionConfig hands the executor", arguments: [
        ("on_off", JSONValue.bool(false)),
        ("brightness", JSONValue.number(72)),
        ("lock", JSONValue.string("unsecured")),
        ("color_hsb", CapabilityValueModel.color(hue: 210, saturation: 80, brightness: 100)),
        ("target_position", JSONValue.string("open")),
        ("color_temperature", JSONValue.number(2700)),
    ])
    func engineRoundTrip(capability: String, written: JSONValue) throws {
        let config: [String: JSONValue] = [
            "device_id": "homekit:lamp:light",
            "capability": .string(capability),
            "value": written,
        ]
        let decoded = try #require(DeviceActionConfig(config: config))
        #expect(decoded.value == written)
        let known = try #require(Capability(string: capability))
        #expect(known.validate(written))
        #expect(Model.editor(for: known, value: written) != .template)
    }

    @Test("the segments, number and popup read back what they wrote")
    func readBack() {
        guard case let .segments(power) = Model.valueEditor(for: .onOff) else {
            Issue.record("expected segments")
            return
        }
        #expect(Model.segment(true, in: power) == "true" && Model.segment(false, in: power) == "false")
        #expect(Model.segment("true", in: power) == nil, "a string is not the boolean")
        #expect(Model.segment(nil, in: power) == nil)
        #expect(Model.number(72) == 72 && Model.number("72") == nil)
        #expect(Model.choice("open") == "open" && Model.choice(3) == "")
    }

    @Test("the text and template editors keep typed literals (D-17)")
    func literalText() {
        for value: JSONValue in [true, 50, "pressed", "{{ trigger.value }}", ["h": 1, "s": 2, "b": 3]] {
            #expect(InspectorFieldCoding.typedValue(InspectorFieldCoding.literalText(value)) == value, "\(value)")
        }
    }

    // MARK: - Capability set v2 (ADR 0034)

    @Test("the new set-points get a slider over their bounds; temperatures stay °C in Set to (D-111)")
    func newNumbers() {
        #expect(Model.editor(for: .targetTemperature, value: nil)
            == .number(unit: "°C", range: NumberRange(minimum: 10, maximum: 38), track: 10 ... 38))
        #expect(Model.editor(for: .heatingThreshold, value: nil)
            == .number(unit: "°C", range: NumberRange(minimum: 0, maximum: 25), track: 0 ... 25))
        #expect(Model.editor(for: .coolingThreshold, value: nil)
            == .number(unit: "°C", range: NumberRange(minimum: 10, maximum: 35), track: 10 ... 35))
        for capability: Capability in [.fanSpeed, .position, .targetHumidity, .humidifierThreshold] {
            #expect(
                Model.editor(for: capability, value: nil)
                    == .number(unit: "%", range: NumberRange(minimum: 0, maximum: 100), track: 0 ... 100),
                "\(capability)"
            )
        }
        #expect(Model.startingValue(for: Model.valueEditor(for: .targetTemperature)) == 10)
    }

    @Test("the words offered come from DeviceKit's subsets, for the chosen device's type (ADR 0034 §5)")
    func subsetsFromDeviceKit() {
        func titles(_ editor: Model.Editor) -> [String] {
            switch editor {
            case let .segments(choices), let .choice(choices): choices.map(\.title)
            default: []
            }
        }
        #expect(titles(Model.valueEditor(for: .securitySystem)) == ["Home", "Away", "Night", "Off"])
        if case .choice = Model.valueEditor(for: .securitySystem) {} else {
            Issue.record("four words are a popup")
        }
        #expect(titles(Model.valueEditor(for: .thermostatMode)) == ["Off", "Heat", "Cool", "Auto"])
        #expect(titles(Model.valueEditor(for: .thermostatMode, on: .heaterCooler)) == ["Heat", "Cool", "Auto"])
        #expect(titles(Model.valueEditor(for: .fanDirection)) == ["Clockwise", "Counterclockwise"])
        #expect(titles(Model.valueEditor(for: .oscillate)) == ["On", "Off"])
        #expect(titles(Model.editor(for: .lock, value: "secured", on: .lock)) == ["Secured", "Unsecured"])
        #expect(Model.startingValue(for: Model.valueEditor(for: .thermostatMode, on: .heaterCooler)) == "heat")
    }

    @Test("every writable capability's starting value is one the device can take")
    func startingValuesAreWritable() {
        for capability in Capability.standard where capability.isWritable {
            for type: DeviceType? in [nil, .heaterCooler, .securitySystem] {
                if let start = Model.startingValue(for: Model.valueEditor(for: capability, on: type)) {
                    #expect(capability.validateWrite(start, on: type), "\(capability) on \(String(describing: type))")
                }
            }
        }
    }
}
