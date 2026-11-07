import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Capability")
struct CapabilityTests {
    @Test(arguments: Capability.standard)
    func standardCapabilitiesRoundTripThroughString(_ capability: Capability) {
        #expect(Capability(string: capability.stringValue) == capability)
    }

    @Test func customCapabilityRoundTripsThroughString() {
        let custom = Capability.custom("000000CA-0000-1000-8000-0026BB765291")
        #expect(custom.stringValue == "custom(000000CA-0000-1000-8000-0026BB765291)")
        #expect(Capability(string: custom.stringValue) == custom)
    }

    @Test func unknownStringFailsToParse() {
        #expect(Capability(string: "not_a_capability") == nil)
    }

    @Test func valueKindSpotChecks() {
        #expect(Capability.brightness.valueKind == .number(unit: "%", min: 0, max: 100))
        #expect(Capability.colorHSB.valueKind == .object)
        #expect(Capability.button.valueKind == .event)
        #expect(Capability.custom("x").valueKind == .any)
        #expect(Capability.lock.valueKind == .enumeration(["secured", "unsecured", "jammed", "unknown"]))
        #expect(Capability.contact.valueKind == .enumeration(["open", "closed"]))
    }

    @Test func validateBrightness() {
        #expect(Capability.brightness.validate(60))
        #expect(!Capability.brightness.validate(101))
        #expect(!Capability.brightness.validate("60"))
    }

    @Test func validateLock() {
        #expect(Capability.lock.validate("secured"))
        #expect(!Capability.lock.validate("open"))
    }

    @Test func validateCustomAcceptsAnything() {
        let custom = Capability.custom("x")
        #expect(custom.validate("hello"))
        #expect(custom.validate(42))
        #expect(custom.validate(true))
        #expect(custom.validate(.object(["a": 1])))
        #expect(custom.validate(.null))
    }

    /// ADR 0034 §3, verbatim: the order is the Controls / Readings order and the sort rank, so a reorder is caught.
    static let adrOrder = """
    on_off, brightness, color_temperature, color_hsb, temperature, humidity, motion, contact, occupancy, lock,
    target_position, current_position, battery, power_state, air_quality, co2, light_level, leak, smoke, button,
    fan_speed, fan_direction, oscillate, fan_mode,
    target_temperature, thermostat_mode, thermostat_state, heating_threshold, cooling_threshold, target_humidity,
    humidifier_threshold, dehumidifier_threshold, humidifier_mode, humidifier_state,
    position, percent_open, position_state, obstruction_detected,
    security_system, carbon_monoxide, carbon_monoxide_level, co2_detected, tampered, fault, low_battery,
    in_use,
    pm2_5, pm10, voc
    """

    @Test func standardOrderIsADR0034Verbatim() {
        let slugs = Self.adrOrder.split { $0 == "," || $0.isWhitespace }.map(String.init)
        #expect(Capability.standard.map(\.stringValue) == slugs)
        #expect(Capability.standard.count == 49)
        #expect(Set(Capability.standard).count == 49)
    }

    /// D-109 (supersedes D-31): exactly twenty writable capabilities.
    @Test func writableSetMatchesD109() {
        let writable: Set<Capability> = [
            .onOff, .brightness, .colorTemperature, .colorHSB, .lock, .targetPosition,
            .fanSpeed, .fanDirection, .oscillate, .fanMode, .targetTemperature, .thermostatMode, .heatingThreshold,
            .coolingThreshold, .targetHumidity, .humidifierThreshold, .dehumidifierThreshold, .humidifierMode,
            .position, .securitySystem,
        ]
        for capability in Capability.standard {
            #expect(capability.isWritable == writable.contains(capability), "\(capability.stringValue)")
        }
        #expect(!Capability.custom("x").isWritable)
        #expect(writable.count == 20)
        #expect(Capability.standard.filter(\.isWritable).count == 20)
    }

    struct KindRow: Sendable, CustomTestStringConvertible {
        let capability: Capability
        let kind: Capability.ValueKind
        var testDescription: String {
            capability.stringValue
        }
    }

    /// ADR 0034 §2: the kind, unit, bounds and enumeration words of each new capability.
    static let newKinds: [KindRow] = [
        KindRow(capability: .fanSpeed, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .fanDirection, kind: .enumeration(["clockwise", "counter_clockwise"])),
        KindRow(capability: .oscillate, kind: .boolean),
        KindRow(capability: .fanMode, kind: .enumeration(["manual", "auto"])),
        KindRow(capability: .targetTemperature, kind: .number(unit: "°C", min: 10, max: 38)),
        KindRow(capability: .thermostatMode, kind: .enumeration(["off", "heat", "cool", "auto"])),
        KindRow(capability: .thermostatState, kind: .enumeration(["off", "idle", "heating", "cooling"])),
        KindRow(capability: .heatingThreshold, kind: .number(unit: "°C", min: 0, max: 25)),
        KindRow(capability: .coolingThreshold, kind: .number(unit: "°C", min: 10, max: 35)),
        KindRow(capability: .targetHumidity, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .humidifierThreshold, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .dehumidifierThreshold, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .humidifierMode, kind: .enumeration(["auto", "humidify", "dehumidify"])),
        KindRow(capability: .humidifierState, kind: .enumeration(["off", "idle", "humidifying", "dehumidifying"])),
        KindRow(capability: .position, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .percentOpen, kind: .number(unit: "%", min: 0, max: 100)),
        KindRow(capability: .positionState, kind: .enumeration(["closing", "opening", "stopped"])),
        KindRow(capability: .obstructionDetected, kind: .boolean),
        KindRow(capability: .securitySystem, kind: .enumeration(["home", "away", "night", "off", "triggered"])),
        KindRow(capability: .carbonMonoxide, kind: .boolean),
        KindRow(capability: .carbonMonoxideLevel, kind: .number(unit: "ppm", min: nil, max: nil)),
        KindRow(capability: .co2Detected, kind: .boolean),
        KindRow(capability: .tampered, kind: .boolean),
        KindRow(capability: .fault, kind: .boolean),
        KindRow(capability: .lowBattery, kind: .boolean),
        KindRow(capability: .inUse, kind: .boolean),
        KindRow(capability: .pm25, kind: .number(unit: "µg/m³", min: nil, max: nil)),
        KindRow(capability: .pm10, kind: .number(unit: "µg/m³", min: nil, max: nil)),
        KindRow(capability: .voc, kind: .number(unit: "µg/m³", min: nil, max: nil)),
    ]

    @Test(arguments: newKinds)
    func newCapabilityKinds(_ row: KindRow) {
        #expect(row.capability.valueKind == row.kind)
    }

    @Test func newKindTableCoversTheTwentyNine() {
        #expect(Self.newKinds.map(\.capability) == Array(Capability.standard.dropFirst(20)))
    }

    @Test func standardCapabilitiesEncodeAsTheirSlug() throws {
        let data = try JSONEncoder().encode(Capability.standard)
        #expect(try JSONDecoder().decode([Capability].self, from: data) == Capability.standard)
        #expect(try String(data: JSONEncoder().encode(Capability.pm25), encoding: .utf8) == #""pm2_5""#)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Capability.self, from: Data(#""fan""#.utf8))
        }
    }

    // MARK: - Settable subsets (ADR 0034 §5)

    @Test func writableValuesTable() {
        #expect(Capability.lock.writableValues == ["secured", "unsecured"])
        #expect(Capability.lock.reportOnlyValues(on: nil) == ["jammed", "unknown"])
        #expect(Capability.securitySystem.writableValues == ["home", "away", "night", "off"])
        #expect(Capability.securitySystem.reportOnlyValues(on: .securitySystem) == ["triggered"])
        #expect(Capability.thermostatMode.writableValues == ["off", "heat", "cool", "auto"])
        #expect(Capability.thermostatMode.writableValues(on: .thermostat) == ["off", "heat", "cool", "auto"])
        #expect(Capability.thermostatMode.writableValues(on: .heaterCooler) == ["heat", "cool", "auto"])
        #expect(Capability.thermostatMode.reportOnlyValues(on: .heaterCooler) == ["off"])
        #expect(Capability.targetPosition.writableValues == ["open", "closed"])
        #expect(Capability.fanMode.writableValues == ["manual", "auto"])
        #expect(Capability.humidifierMode.writableValues == ["auto", "humidify", "dehumidify"])
        #expect(Capability.fanDirection.writableValues == ["clockwise", "counter_clockwise"])
    }

    @Test(arguments: Capability.standard)
    func writableValuesOnlyForWritableEnumerations(_ capability: Capability) {
        let isWritableEnumeration = if case .enumeration = capability.valueKind {
            capability.isWritable
        } else {
            false
        }
        #expect((capability.writableValues != nil) == isWritableEnumeration)
        if !capability.isWritable {
            #expect(capability.reportOnlyValues(on: nil).isEmpty)
        }
    }

    @Test func validateWriteUsesTheSubset() {
        #expect(Capability.lock.validate("jammed"))
        #expect(!Capability.lock.validateWrite("jammed", on: .lock))
        #expect(Capability.lock.validateWrite("secured", on: .lock))
        #expect(Capability.securitySystem.validate("triggered"))
        #expect(!Capability.securitySystem.validateWrite("triggered", on: nil))
        #expect(Capability.securitySystem.validateWrite("night", on: .securitySystem))
        #expect(Capability.thermostatMode.validateWrite("off", on: .thermostat))
        #expect(Capability.thermostatMode.validateWrite("off", on: nil))
        #expect(!Capability.thermostatMode.validateWrite("off", on: .heaterCooler))
        #expect(Capability.thermostatMode.validateWrite("cool", on: .heaterCooler))
        #expect(Capability.fanSpeed.validateWrite(33.3, on: .fan))
        #expect(!Capability.fanSpeed.validateWrite(101, on: .fan))
        #expect(Capability.targetTemperature.validateWrite(21.5, on: .thermostat))
        #expect(!Capability.targetTemperature.validateWrite(40, on: .thermostat))
        #expect(!Capability.temperature.validateWrite(21, on: .sensor))
        #expect(!Capability.custom("x").validateWrite(1, on: nil))
    }
}
