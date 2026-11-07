@testable import DeviceKit
import FlowEngine
import Testing

/// ADR 0025 §1 value normalisation (HAP → ours) and D-109 denormalisation (ours → HAP); the ADR 0034 rows in
/// detail are in `HomeKitClimateMappingTests` and `HomeKitCoverMappingTests`.
@Suite("HomeKitMapping values")
struct HomeKitValueTests {
    typealias Char = HAPCharacteristic

    struct Case: Sendable, CustomTestStringConvertible {
        let characteristic: String
        let capability: Capability
        let hap: JSONValue
        let ours: JSONValue
        var testDescription: String {
            "\(capability.stringValue) \(hap) → \(ours)"
        }
    }

    static let normalizations: [Case] = [
        Case(characteristic: Char.on, capability: .onOff, hap: true, ours: true),
        Case(characteristic: Char.on, capability: .onOff, hap: 0, ours: false),
        Case(characteristic: Char.on, capability: .onOff, hap: "yes", ours: .null),
        Case(characteristic: Char.active, capability: .onOff, hap: 1, ours: true),
        Case(characteristic: Char.brightness, capability: .brightness, hap: 60, ours: 60),
        Case(characteristic: Char.colorTemperature, capability: .colorTemperature, hap: 370, ours: 2703),
        Case(characteristic: Char.colorTemperature, capability: .colorTemperature, hap: 0, ours: .null),
        Case(characteristic: Char.hue, capability: .colorHSB, hap: 30, ours: 30),
        Case(characteristic: Char.currentTemperature, capability: .temperature, hap: 21.5, ours: 21.5),
        Case(characteristic: Char.currentRelativeHumidity, capability: .humidity, hap: 48, ours: 48),
        Case(characteristic: Char.motionDetected, capability: .motion, hap: true, ours: true),
        Case(characteristic: Char.motionDetected, capability: .motion, hap: 0, ours: false),
        Case(characteristic: Char.contactSensorState, capability: .contact, hap: 0, ours: "closed"),
        Case(characteristic: Char.contactSensorState, capability: .contact, hap: 1, ours: "open"),
        Case(characteristic: Char.occupancyDetected, capability: .occupancy, hap: 1, ours: true),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: 0, ours: "unsecured"),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: 1, ours: "secured"),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: 2, ours: "jammed"),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: 3, ours: "unknown"),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: 7, ours: .null),
        Case(characteristic: Char.lockCurrentState, capability: .lock, hap: "1", ours: .null),
        Case(characteristic: Char.lockTargetState, capability: .lock, hap: 1, ours: "secured"),
        Case(characteristic: Char.targetDoorState, capability: .targetPosition, hap: 0, ours: "open"),
        Case(characteristic: Char.targetDoorState, capability: .targetPosition, hap: 1, ours: "closed"),
        Case(characteristic: Char.currentDoorState, capability: .currentPosition, hap: 2, ours: "opening"),
        Case(characteristic: Char.currentDoorState, capability: .currentPosition, hap: 3, ours: "closing"),
        Case(characteristic: Char.currentDoorState, capability: .currentPosition, hap: 4, ours: "stopped"),
        Case(characteristic: Char.batteryLevel, capability: .battery, hap: 87, ours: 87),
        Case(characteristic: Char.outletInUse, capability: .powerState, hap: true, ours: "on"),
        Case(characteristic: Char.outletInUse, capability: .powerState, hap: 0, ours: "off"),
        Case(characteristic: Char.outletInUse, capability: .powerState, hap: "x", ours: .null),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 0, ours: .null),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 1, ours: "excellent"),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 2, ours: "good"),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 3, ours: "fair"),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 4, ours: "inferior"),
        Case(characteristic: Char.airQuality, capability: .airQuality, hap: 5, ours: "poor"),
        Case(characteristic: Char.carbonDioxideLevel, capability: .co2, hap: 612, ours: 612),
        Case(characteristic: Char.currentAmbientLightLevel, capability: .lightLevel, hap: 12.5, ours: 12.5),
        Case(characteristic: Char.leakDetected, capability: .leak, hap: 1, ours: true),
        Case(characteristic: Char.smokeDetected, capability: .smoke, hap: 0, ours: false),
        Case(characteristic: Char.programmableSwitchEvent, capability: .button, hap: 0, ours: ["press": "single"]),
        Case(characteristic: Char.programmableSwitchEvent, capability: .button, hap: 1, ours: ["press": "double"]),
        Case(characteristic: Char.programmableSwitchEvent, capability: .button, hap: 2, ours: ["press": "long"]),
        Case(characteristic: Char.programmableSwitchEvent, capability: .button, hap: 3, ours: .null),
        Case(characteristic: Char.programmableSwitchEvent, capability: .button, hap: .null, ours: .null),
        Case(characteristic: Char.rotationSpeed, capability: .custom(Char.rotationSpeed), hap: 35, ours: 35),
        Case(characteristic: Char.rotationSpeed, capability: .fanSpeed, hap: 35, ours: 35),
        Case(characteristic: Char.swingMode, capability: .oscillate, hap: 1, ours: true),
        Case(characteristic: Char.targetPosition, capability: .position, hap: 40, ours: 40),
        Case(characteristic: Char.currentPosition, capability: .percentOpen, hap: 30, ours: 30),
        Case(characteristic: Char.securitySystemCurrentState, capability: .securitySystem, hap: 4, ours: "triggered"),
        Case(characteristic: Char.targetHeaterCoolerState, capability: .thermostatMode, hap: 0, ours: "auto"),
        Case(characteristic: Char.carbonMonoxideDetected, capability: .carbonMonoxide, hap: 1, ours: true),
        Case(characteristic: Char.statusLowBattery, capability: .lowBattery, hap: 0, ours: false),
        Case(characteristic: Char.contactSensorState, capability: .custom(Char.contactSensorState), hap: 1, ours: 1),
    ]

    @Test(arguments: normalizations)
    func normalizes(_ row: Case) {
        let value = HomeKitMapping.normalize(row.hap, characteristic: row.characteristic, capability: row.capability)
        #expect(value == row.ours)
    }

    /// Every writable (D-109) capability: ours → HAP → ours is the identity.
    static let writable: [Case] = [
        Case(characteristic: Char.on, capability: .onOff, hap: true, ours: true),
        Case(characteristic: Char.on, capability: .onOff, hap: false, ours: false),
        Case(characteristic: Char.active, capability: .onOff, hap: 1, ours: true),
        Case(characteristic: Char.active, capability: .onOff, hap: 0, ours: false),
        Case(characteristic: Char.brightness, capability: .brightness, hap: 60, ours: 60),
        Case(characteristic: Char.colorTemperature, capability: .colorTemperature, hap: 400, ours: 2500),
        Case(characteristic: Char.colorTemperature, capability: .colorTemperature, hap: 250, ours: 4000),
        Case(characteristic: Char.lockTargetState, capability: .lock, hap: 1, ours: "secured"),
        Case(characteristic: Char.lockTargetState, capability: .lock, hap: 0, ours: "unsecured"),
        Case(characteristic: Char.targetDoorState, capability: .targetPosition, hap: 0, ours: "open"),
        Case(characteristic: Char.targetDoorState, capability: .targetPosition, hap: 1, ours: "closed"),
        Case(characteristic: Char.rotationSpeed, capability: .fanSpeed, hap: 50, ours: 50),
        Case(characteristic: Char.rotationDirection, capability: .fanDirection, hap: 1, ours: "counter_clockwise"),
        Case(characteristic: Char.swingMode, capability: .oscillate, hap: 0, ours: false),
        Case(characteristic: Char.targetFanState, capability: .fanMode, hap: 1, ours: "auto"),
        Case(characteristic: Char.targetAirPurifierState, capability: .fanMode, hap: 0, ours: "manual"),
        Case(characteristic: Char.targetTemperature, capability: .targetTemperature, hap: 21.5, ours: 21.5),
        Case(characteristic: Char.targetHeatingCoolingState, capability: .thermostatMode, hap: 3, ours: "auto"),
        Case(characteristic: Char.targetHeaterCoolerState, capability: .thermostatMode, hap: 2, ours: "cool"),
        Case(characteristic: Char.heatingThresholdTemperature, capability: .heatingThreshold, hap: 18, ours: 18),
        Case(characteristic: Char.coolingThresholdTemperature, capability: .coolingThreshold, hap: 26, ours: 26),
        Case(characteristic: Char.targetRelativeHumidity, capability: .targetHumidity, hap: 45, ours: 45),
        Case(
            characteristic: Char.relativeHumidityHumidifierThreshold,
            capability: .humidifierThreshold,
            hap: 40,
            ours: 40
        ),
        Case(
            characteristic: Char.relativeHumidityDehumidifierThreshold,
            capability: .dehumidifierThreshold,
            hap: 60,
            ours: 60
        ),
        Case(
            characteristic: Char.targetHumidifierDehumidifierState,
            capability: .humidifierMode,
            hap: 2,
            ours: "dehumidify"
        ),
        Case(characteristic: Char.targetPosition, capability: .position, hap: 75, ours: 75),
        Case(characteristic: Char.securitySystemTargetState, capability: .securitySystem, hap: 2, ours: "night"),
    ]

    /// The write table covers exactly the twenty writable capabilities.
    @Test func everyWritableCapabilityHasAWriteCharacteristic() {
        #expect(Set(HomeKitMapping.writeCharacteristics.keys) == Set(Capability.standard.filter(\.isWritable)))
    }

    @Test(arguments: writable)
    func roundTrips(_ row: Case) throws {
        let hap = try HomeKitMapping.denormalize(
            row.ours,
            capability: row.capability,
            characteristic: row.characteristic
        )
        #expect(hap == row.hap)
        #expect(HomeKitMapping.normalize(hap, characteristic: row.characteristic, capability: row.capability) == row
            .ours)
    }

    @Test func colorHSBRoundTripsThroughItsThreeCharacteristics() throws {
        let color: JSONValue = ["h": 30, "s": 20, "b": 50]
        let hue = try HomeKitMapping.denormalize(color, capability: .colorHSB, characteristic: Char.hue)
        let saturation = try HomeKitMapping.denormalize(color, capability: .colorHSB, characteristic: Char.saturation)
        let brightness = try HomeKitMapping.denormalize(color, capability: .colorHSB, characteristic: Char.brightness)
        #expect([hue, saturation, brightness] == [30, 20, 50])
        #expect(HomeKitMapping.assembleColorHSB(hue: hue, saturation: saturation, brightness: brightness) == color)
    }

    @Test func colorHSBAcceptsLongKeysAndDefaultsBrightness() throws {
        let color: JSONValue = ["hue": 200.5, "saturation": 80]
        #expect(try HomeKitMapping.denormalize(color, capability: .colorHSB, characteristic: Char.hue) == 200.5)
        #expect(try HomeKitMapping.denormalize(color, capability: .colorHSB, characteristic: Char.saturation) == 80)
        #expect(HomeKitMapping.assembleColorHSB(hue: 200.5, saturation: 80, brightness: nil) == [
            "h": 200.5,
            "s": 80,
            "b": 100,
        ])
        #expect(HomeKitMapping.assembleColorHSB(hue: nil, saturation: 80, brightness: 1) == .null)
        #expect(HomeKitMapping.assembleColorHSB(hue: 1, saturation: "x", brightness: 1) == .null)
    }

    @Test func kelvinClampsToCharacteristicRange() throws {
        let bounded = HAPMetadata(minValue: 153, maxValue: 454)
        let denormalize = { (kelvin: JSONValue, metadata: HAPMetadata?) in
            try HomeKitMapping.denormalize(
                kelvin,
                capability: .colorTemperature,
                characteristic: Char.colorTemperature,
                metadata: metadata
            )
        }
        #expect(try denormalize(1000, nil) == 500)
        #expect(try denormalize(10000, nil) == 140)
        #expect(try denormalize(1000, bounded) == 454)
        #expect(try denormalize(10000, bounded) == 153)
        #expect(try denormalize(2700, bounded) == 370)
    }

    @Test func numbersClampAndBrightnessRounds() throws {
        let percent = HAPMetadata(minValue: 0, maxValue: 100, stepValue: 1, units: "percentage")
        let brightness = { (value: JSONValue, characteristic: String) in
            try HomeKitMapping.denormalize(
                value,
                capability: .brightness,
                characteristic: characteristic,
                metadata: percent
            )
        }
        #expect(try brightness(150, Char.brightness) == 100)
        #expect(try brightness(-5, Char.brightness) == 0)
        #expect(try brightness(60.4, Char.brightness) == 60)
        let hue = try HomeKitMapping.denormalize(
            ["h": 400.5, "s": 1],
            capability: .colorHSB,
            characteristic: Char.hue,
            metadata: HAPMetadata(minValue: 0, maxValue: 360)
        )
        #expect(hue == 360)
        #expect(try HomeKitMapping.denormalize(["h": 12.5], capability: .colorHSB, characteristic: Char.hue) == 12.5)
    }

    struct Failure: Sendable, CustomTestStringConvertible {
        let value: JSONValue
        let capability: Capability
        let characteristic: String
        let error: HomeKitMappingError
        var testDescription: String {
            "\(capability.stringValue) \(value)"
        }
    }

    static let failures: [Failure] = [
        Failure(
            value: 21,
            capability: .temperature,
            characteristic: Char.currentTemperature,
            error: .notWritable(.temperature)
        ),
        Failure(
            value: 1,
            capability: .custom(Char.rotationSpeed),
            characteristic: Char.rotationSpeed,
            error: .notWritable(.custom(Char.rotationSpeed))
        ),
        Failure(
            value: "secured",
            capability: .lock,
            characteristic: Char.lockCurrentState,
            error: .unsupportedCharacteristic(.lock, characteristic: Char.lockCurrentState)
        ),
        Failure(
            value: 50,
            capability: .brightness,
            characteristic: Char.on,
            error: .unsupportedCharacteristic(.brightness, characteristic: Char.on)
        ),
        Failure(
            value: "jammed",
            capability: .lock,
            characteristic: Char.lockTargetState,
            error: .invalidValue(.lock, "jammed")
        ),
        Failure(value: 1, capability: .lock, characteristic: Char.lockTargetState, error: .invalidValue(.lock, 1)),
        Failure(value: "yes", capability: .onOff, characteristic: Char.on, error: .invalidValue(.onOff, "yes")),
        Failure(
            value: "warm",
            capability: .colorTemperature,
            characteristic: Char.colorTemperature,
            error: .invalidValue(.colorTemperature, "warm")
        ),
        Failure(
            value: 0,
            capability: .colorTemperature,
            characteristic: Char.colorTemperature,
            error: .invalidValue(.colorTemperature, 0)
        ),
        Failure(
            value: "x",
            capability: .brightness,
            characteristic: Char.brightness,
            error: .invalidValue(.brightness, "x")
        ),
        Failure(
            value: ["s": 1],
            capability: .colorHSB,
            characteristic: Char.hue,
            error: .invalidValue(.colorHSB, ["s": 1])
        ),
        Failure(value: 30, capability: .colorHSB, characteristic: Char.hue, error: .invalidValue(.colorHSB, 30)),
        Failure(
            value: 50,
            capability: .fanSpeed,
            characteristic: Char.on,
            error: .unsupportedCharacteristic(.fanSpeed, characteristic: Char.on)
        ),
        Failure(
            value: "off",
            capability: .thermostatMode,
            characteristic: Char.targetHeaterCoolerState,
            error: .invalidValue(.thermostatMode, "off")
        ),
        Failure(
            value: "triggered",
            capability: .securitySystem,
            characteristic: Char.securitySystemTargetState,
            error: .invalidValue(.securitySystem, "triggered")
        ),
        Failure(
            value: "away",
            capability: .securitySystem,
            characteristic: Char.securitySystemCurrentState,
            error: .unsupportedCharacteristic(.securitySystem, characteristic: Char.securitySystemCurrentState)
        ),
        Failure(
            value: 30,
            capability: .percentOpen,
            characteristic: Char.currentPosition,
            error: .notWritable(.percentOpen)
        ),
    ]

    @Test(arguments: failures)
    func denormalizeRejects(_ row: Failure) {
        #expect(throws: row.error) {
            try HomeKitMapping.denormalize(row.value, capability: row.capability, characteristic: row.characteristic)
        }
    }

    @Test func mappingErrorsBecomeDeviceErrors() {
        #expect(HomeKitMappingError.notWritable(.smoke).deviceError == .notWritable(.smoke))
        #expect(HomeKitMappingError.unsupportedCharacteristic(.lock, characteristic: "x")
            .deviceError == .notWritable(.lock))
        #expect(HomeKitMappingError.invalidValue(.lock, "open").deviceError == .invalidValue(.lock, "open"))
    }

    @Test func readOnlyCodecsNeverEncode() {
        #expect(HomeKitMapping.encode("on", codec: .inUse, characteristic: Char.outletInUse, metadata: nil) == nil)
        #expect(HomeKitMapping.encode(
            ["press": "single"],
            codec: .press,
            characteristic: Char.programmableSwitchEvent,
            metadata: nil
        ) == nil)
    }
}
