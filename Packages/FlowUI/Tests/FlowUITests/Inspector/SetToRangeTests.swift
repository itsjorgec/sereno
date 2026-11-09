// SetToRangeTests — the Device Action's "Set to" slider takes the device page's `SliderScale` when the step's devices
// report their own range (D-115, extended to the inspector 2026-11-09): one device's range, the range several share
// (narrowest bounds, coarsest step), and today's static bounds for "Any device" or a device that reports none. The
// value stored in the Flow stays in the stored unit.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Inspector — Set to takes the devices' own range (D-115)")
struct SetToRangeTests {
    typealias Model = CapabilityValueModel

    private static func device(
        _ name: String,
        type: DeviceType = .fan,
        capability: Capability = .fanSpeed,
        range: CapabilityRange? = nil
    ) -> Device {
        Device(
            id: DeviceID(backend: "homekit", accessory: name, service: "1"), backend: "homekit", name: name,
            room: "Office", type: type, capabilities: [capability], reachable: true, lastSeen: nil, state: [:],
            capabilityRanges: range.map { [capability: $0] } ?? [:]
        )
    }

    private static func scale(
        _ capability: Capability, selection: [Device], devices: [Device]? = nil,
        unit temperatureUnit: TemperatureUnit = .celsius
    ) -> SliderScale? {
        let range = Model.deviceRange(
            of: capability, selection: selection.map(\.id.rawValue), devices: devices ?? selection
        )
        return Model.scale(
            for: Model.valueEditor(for: capability), capability: capability, range: range,
            temperatureUnit: temperatureUnit
        )
    }

    @Test func oneDeviceWithAQuarterStepSnapsAndWritesTheStep() throws {
        let fan = Self.device("Fan", range: CapabilityRange(min: 0, max: 100, step: 25))
        let scale = try #require(Self.scale(.fanSpeed, selection: [fan]))
        #expect(scale.range == 0 ... 100 && scale.step == 25)
        #expect(scale.snap(30) == 25)
        #expect(scale.snap(90) == 100, "within half a step of the end is the end")
        #expect(Model.storedValue(fromSlider: 30, scale: scale) == .number(25))
        #expect(scale.tickFractions == [0, 0.25, 0.5, 0.75, 1])
        #expect(Model.help(scale: scale, capability: .fanSpeed, hasMark: false) == "From 0 to 100%.")
    }

    @Test func aThermostatStepsInHalfDegreesFahrenheitAndStoresCelsius() throws {
        let thermostat = Self.device(
            "Thermostat", type: .thermostat, capability: .targetTemperature,
            range: CapabilityRange(min: 10, max: 38, step: 0.1)
        )
        let scale = try #require(Self.scale(.targetTemperature, selection: [thermostat], unit: .fahrenheit))
        #expect(scale.unit == "°F" && scale.step == 0.5)
        #expect(scale.range == 50 ... 100, "100.4 °F rounds inward to the step")
        #expect(Model.shownNumber(.number(20.8), typed: nil, scale: scale) == 69.5, "not 69.4 °F")
        #expect(Model.spoken(scale.roundedForDisplay(scale.shown(20.8)), unit: scale.unit) == "69.5 °F")
        #expect(Model.storedValue(fromSlider: 70.5, scale: scale) == .number(21.4), "°C to one decimal")
        #expect(Model.storedValue(fromSlider: 69.4, scale: scale) == .number(20.8))
        #expect(Model.help(scale: scale, capability: .targetTemperature, hasMark: true)
            == "From 50 to 100 °F. The mark on the track is where the device is now.")
    }

    @Test func aTypedNumberIsConvertedNotSnappedAndNotRewritten() throws {
        let thermostat = Self.device(
            "Thermostat", type: .thermostat, capability: .targetTemperature,
            range: CapabilityRange(min: 10, max: 38, step: 0.5)
        )
        let scale = try #require(Self.scale(.targetTemperature, selection: [thermostat], unit: .fahrenheit))
        let stored = Model.storedValue(typed: 70, scale: scale)
        #expect(stored == .number(21.1))
        #expect(Model.shownNumber(stored, typed: 70, scale: scale) == 70, "the field keeps what was typed")
        #expect(Model.shownNumber(stored, typed: nil, scale: scale) == 70, "21.1 °C reads 70 °F at a 1 °F step")
        let fan = Self.device("Fan", range: CapabilityRange(min: 0, max: 100, step: 25))
        let fanScale = try #require(Self.scale(.fanSpeed, selection: [fan]))
        #expect(Model.storedValue(typed: 30, scale: fanScale) == .number(30), "the device rounds a typed number")
        #expect(Model.problem(.number(30), scale: fanScale, capability: .fanSpeed) == nil)
    }

    @Test func severalDevicesShareTheNarrowestBoundsAndTheCoarsestStep() throws {
        let quarter = Self.device("Quarter", range: CapabilityRange(min: 0, max: 100, step: 25))
        let tenth = Self.device("Tenth", range: CapabilityRange(min: 20, max: 80, step: 10))
        let shared = SliderScale.sharedRange(.fanSpeed, on: [quarter, tenth])
        #expect(shared == CapabilityRange(min: 20, max: 80, step: 25))
        let scale = try #require(Self.scale(.fanSpeed, selection: [quarter, tenth]))
        #expect(scale.range == 20 ... 80 && scale.step == 25)
        #expect(scale.snap(40) == 45, "steps count from the shared minimum")
        #expect(Model.problem(.number(90), scale: scale, capability: .fanSpeed) == "Enter a number from 20 to 80%.")
    }

    @Test func boundsThatDoNotOverlapFallBackToTheStaticBounds() {
        let low = Self.device("Low", range: CapabilityRange(min: 0, max: 30))
        let high = Self.device("High", range: CapabilityRange(min: 60, max: 100))
        #expect(SliderScale.sharedRange(.fanSpeed, on: [low, high]) == nil)
        #expect(Self.scale(.fanSpeed, selection: [low, high]) == nil)
    }

    @Test func aDeviceWithoutARangeKeepsTodaysSlider() {
        let plain = Self.device("Plain")
        #expect(Self.scale(.fanSpeed, selection: [plain]) == nil)
        let ranged = Self.device("Ranged", range: CapabilityRange(min: 0, max: 100, step: 25))
        #expect(Self.scale(.fanSpeed, selection: [ranged, plain]) == nil, "every device must report one")
        // Today's editor is unchanged: static bounds, whole numbers, °C.
        guard case let .number(unit, _, track) = Model.valueEditor(for: .targetTemperature) else {
            Issue.record("a temperature is a number")
            return
        }
        #expect(unit == "°C" && track == 10 ... 38)
    }

    @Test func aThermostatWithoutARangeStillShowsTheMacsUnitAndStoresCelsius() throws {
        // D-111 note 2026-11-09: "Set to" shows the Mac's unit whether or not the device reports a range.
        let thermostat = Self.device("Thermostat", type: .thermostat, capability: .targetTemperature)
        let scale = try #require(Self.scale(.targetTemperature, selection: [thermostat], unit: .fahrenheit))
        #expect(scale.unit == "°F" && scale.step == 1 && scale.displayStep == nil && scale.device == nil)
        #expect(scale.range == 50 ... 100, "10 to 38 °C, rounded inward to whole °F")
        #expect(scale.tickFractions.isEmpty)
        #expect(Model.shownNumber(.number(20.8), typed: nil, scale: scale) == 69.4, "one decimal without a step")
        #expect(Model.storedValue(fromSlider: 70, scale: scale) == .number(21.1), "°C to one decimal")
        #expect(Model.storedValue(typed: 69.4, scale: scale) == .number(20.8))
        #expect(Model.help(scale: scale, capability: .targetTemperature, hasMark: false) == "From 50 to 100 °F.")
        #expect(Model.problem(.number(40), scale: scale, capability: .targetTemperature)
            == "Enter a number from 50 to 100 °F.")
        #expect(Model.problem(.number(38), scale: scale, capability: .targetTemperature) == nil)
        // "Any device" too: the same unit for every thermostat.
        let any = Model.scale(
            for: Model.valueEditor(for: .targetTemperature), capability: .targetTemperature,
            range: Model.deviceRange(of: .targetTemperature, selection: [AnyDeviceChoice.value], devices: []),
            temperatureUnit: .fahrenheit
        )
        #expect(any?.unit == "°F" && any?.range == 50 ... 100)
    }

    @Test func aTemplateInSetToIsUntouched() {
        let template: JSONValue = "{{ trigger.value }}"
        let editor = Model.editor(for: .targetTemperature, value: template)
        #expect(editor == .template)
        #expect(Model.scale(
            for: editor, capability: .targetTemperature, range: nil, temperatureUnit: .fahrenheit
        ) == nil, "no slider, no conversion: the template text is stored as typed")
    }

    @Test func anyDeviceKeepsTheStaticBounds() {
        let fan = Self.device("Fan", range: CapabilityRange(min: 0, max: 100, step: 25))
        #expect(Model.deviceRange(of: .fanSpeed, selection: [AnyDeviceChoice.value], devices: [fan]) == nil)
    }

    @Test func aDeviceNotInTheHomeGivesNoRange() {
        let fan = Self.device("Fan", range: CapabilityRange(min: 0, max: 100, step: 25))
        let gone = Self.device("Gone", range: CapabilityRange(min: 0, max: 100, step: 25))
        #expect(Self.scale(.fanSpeed, selection: [fan, gone], devices: [fan]) == nil)
        #expect(Model.deviceRange(of: nil, selection: [fan.id.rawValue], devices: [fan]) == nil)
    }

    @Test func theNowLineOfOneDeviceRoundsAsItsSliderDoes() throws {
        let thermostat = Device(
            id: DeviceID(backend: "homekit", accessory: "T", service: "1"), backend: "homekit", name: "Thermostat",
            room: "Hall", type: .thermostat, capabilities: [.targetTemperature, .temperature], reachable: true,
            lastSeen: nil, state: ["target_temperature": 20.8, "temperature": 20.8],
            capabilityRanges: [
                .targetTemperature: CapabilityRange(min: 10, max: 38, step: 0.5),
                .temperature: CapabilityRange(min: 0, max: 100, step: 0.5),
            ]
        )
        func line(_ capability: Capability) throws -> String {
            let key = CapabilityNowKey(selection: [thermostat.id.rawValue], capability: capability)
            let snapshot = CapabilityNowSnapshot.make(key: key, devices: [thermostat])
            return try #require(CapabilityNowLine.make(key: key, snapshot: snapshot, log: .off, now: Date())).text
        }
        // The tests run in °C (DeviceKit's default), where the display step is the device's 0.5 °C.
        #expect(try line(.targetTemperature) == "Now 21 °C", "the set-point rounds to the slider's step")
        #expect(try line(.temperature) == "Now 20.8 °C", "a reading keeps one decimal")
        #expect(SliderScale.format(
            .number(20.8), for: .targetTemperature, range: CapabilityRange(min: 10, max: 38, step: 0.1),
            temperatureUnit: .fahrenheit
        ) == "69.5 °F")
    }

    @Test func onlyASliderTakesTheScale() {
        let range = CapabilityRange(min: 0, max: 100, step: 25)
        #expect(Model.scale(for: Model.valueEditor(for: .onOff), capability: .onOff, range: range) == nil)
        #expect(Model.scale(for: .template, capability: .fanSpeed, range: range) == nil)
    }
}
