@testable import DeviceKit
import FlowEngine
import Testing

/// ADR 0034 §2, §5, §6: fans, climate, humidity, air quality, safety and status flags, valves.
@Suite("HomeKitMapping climate, fans, air, status (ADR 0034)")
struct HomeKitClimateMappingTests {
    typealias Char = HAPCharacteristic

    struct MapRow: Sendable, CustomTestStringConvertible {
        let characteristic: String
        let capability: Capability
        var testDescription: String {
            capability.stringValue
        }
    }

    /// The "any" scope rows of the ADR table: the characteristic maps in every service.
    static let anywhere: [MapRow] = [
        MapRow(characteristic: Char.rotationSpeed, capability: .fanSpeed),
        MapRow(characteristic: Char.rotationDirection, capability: .fanDirection),
        MapRow(characteristic: Char.swingMode, capability: .oscillate),
        MapRow(characteristic: Char.targetFanState, capability: .fanMode),
        MapRow(characteristic: Char.targetAirPurifierState, capability: .fanMode),
        MapRow(characteristic: Char.targetTemperature, capability: .targetTemperature),
        MapRow(characteristic: Char.targetHeatingCoolingState, capability: .thermostatMode),
        MapRow(characteristic: Char.targetHeaterCoolerState, capability: .thermostatMode),
        MapRow(characteristic: Char.currentHeatingCoolingState, capability: .thermostatState),
        MapRow(characteristic: Char.currentHeaterCoolerState, capability: .thermostatState),
        MapRow(characteristic: Char.heatingThresholdTemperature, capability: .heatingThreshold),
        MapRow(characteristic: Char.coolingThresholdTemperature, capability: .coolingThreshold),
        MapRow(characteristic: Char.targetRelativeHumidity, capability: .targetHumidity),
        MapRow(characteristic: Char.relativeHumidityHumidifierThreshold, capability: .humidifierThreshold),
        MapRow(characteristic: Char.relativeHumidityDehumidifierThreshold, capability: .dehumidifierThreshold),
        MapRow(characteristic: Char.targetHumidifierDehumidifierState, capability: .humidifierMode),
        MapRow(characteristic: Char.currentHumidifierDehumidifierState, capability: .humidifierState),
        MapRow(characteristic: Char.obstructionDetected, capability: .obstructionDetected),
        MapRow(characteristic: Char.carbonMonoxideDetected, capability: .carbonMonoxide),
        MapRow(characteristic: Char.carbonMonoxideLevel, capability: .carbonMonoxideLevel),
        MapRow(characteristic: Char.carbonDioxideDetected, capability: .co2Detected),
        MapRow(characteristic: Char.statusTampered, capability: .tampered),
        MapRow(characteristic: Char.statusFault, capability: .fault),
        MapRow(characteristic: Char.statusLowBattery, capability: .lowBattery),
        MapRow(characteristic: Char.inUse, capability: .inUse),
        MapRow(characteristic: Char.pm25Density, capability: .pm25),
        MapRow(characteristic: Char.pm10Density, capability: .pm10),
        MapRow(characteristic: Char.vocDensity, capability: .voc),
    ]

    static let someServices = [
        HAPService.fan, HAPService.fanV2, HAPService.airPurifier, HAPService.heaterCooler, HAPService.humidifier,
        HAPService.thermostat, HAPService.light, HAPService.carbonMonoxide, HAPService.valve,
        "E863F007-079E-48FF-8F27-9C2605A29F52",
    ]

    @Test(arguments: anywhere)
    func mapsInEveryService(_ row: MapRow) {
        for service in Self.someServices {
            #expect(
                HomeKitMapping.capability(forCharacteristic: row.characteristic, in: service) == row.capability,
                "\(service)"
            )
            #expect(HomeKitMapping.capability(forCharacteristic: row.characteristic.lowercased(), in: service)
                == row.capability)
        }
    }

    /// Active (0xB0) is `on_off` in the seven services of ADR 0034 §4 and `custom` elsewhere.
    @Test(arguments: [
        (HAPService.fanV2, true), (HAPService.humidifier, true), (HAPService.heaterCooler, true),
        (HAPService.airPurifier, true), (HAPService.valve, true), (HAPService.irrigationSystem, true),
        (HAPService.faucet, true), (HAPService.thermostat, false), (HAPService.light, false),
        ("000000D8-0000-1000-8000-0026BB765291", false),
    ])
    func activeIsOnOffInItsServices(service: String, maps: Bool) throws {
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: service) == (maps ? .onOff : nil))
        let device = try #require(HomeKitMapping.devices(from: HAP.accessory([
            HAP.service("SVC", service, [HAP.char(Char.active, 1, writable: true)]),
        ])).first)
        #expect(device.capabilities == [maps ? .onOff : .custom(Char.active)])
        #expect(device.state[maps ? "on_off" : "custom(\(Char.active))"] == (maps ? true : 1))
    }

    struct LabelRow: Sendable, CustomTestStringConvertible {
        let characteristic: String
        let capability: Capability
        let labels: [String]
        let writable: Bool
        var testDescription: String {
            "\(capability.stringValue) \(characteristic.prefix(8))"
        }
    }

    static let labelRows: [LabelRow] = [
        LabelRow(
            characteristic: Char.rotationDirection, capability: .fanDirection,
            labels: ["clockwise", "counter_clockwise"], writable: true
        ),
        LabelRow(characteristic: Char.targetFanState, capability: .fanMode, labels: ["manual", "auto"], writable: true),
        LabelRow(
            characteristic: Char.targetAirPurifierState, capability: .fanMode,
            labels: ["manual", "auto"], writable: true
        ),
        LabelRow(
            characteristic: Char.targetHeatingCoolingState, capability: .thermostatMode,
            labels: ["off", "heat", "cool", "auto"], writable: true
        ),
        LabelRow(
            characteristic: Char.targetHeaterCoolerState, capability: .thermostatMode,
            labels: ["auto", "heat", "cool"], writable: true
        ),
        LabelRow(
            characteristic: Char.currentHeatingCoolingState, capability: .thermostatState,
            labels: ["off", "heating", "cooling"], writable: false
        ),
        LabelRow(
            characteristic: Char.currentHeaterCoolerState, capability: .thermostatState,
            labels: ["off", "idle", "heating", "cooling"], writable: false
        ),
        LabelRow(
            characteristic: Char.targetHumidifierDehumidifierState, capability: .humidifierMode,
            labels: ["auto", "humidify", "dehumidify"], writable: true
        ),
        LabelRow(
            characteristic: Char.currentHumidifierDehumidifierState, capability: .humidifierState,
            labels: ["off", "idle", "humidifying", "dehumidifying"], writable: false
        ),
    ]

    /// Every enumeration label round-trips: HAP index → word, and for a writable one word → index.
    @Test(arguments: labelRows)
    func labelsRoundTrip(_ row: LabelRow) throws {
        for (index, word) in row.labels.enumerated() {
            let hap = JSONValue.number(Double(index))
            #expect(HomeKitMapping.normalize(hap, characteristic: row.characteristic, capability: row.capability)
                == .string(word))
            if row.writable {
                #expect(try HomeKitMapping.denormalize(
                    .string(word),
                    capability: row.capability,
                    characteristic: row.characteristic
                ) == hap)
            }
        }
        let outOfRange = JSONValue.number(Double(row.labels.count))
        #expect(HomeKitMapping.normalize(outOfRange, characteristic: row.characteristic, capability: row.capability)
            == .null)
        if case let .enumeration(words) = row.capability.valueKind {
            #expect(Set(row.labels).isSubset(of: Set(words)))
        }
    }

    /// The `writableValues` table agrees with what each write characteristic's codec can encode.
    @Test(arguments: [
        (Capability.fanDirection, DeviceType.fan, Char.rotationDirection),
        (.fanMode, .fan, Char.targetFanState),
        (.fanMode, .airPurifier, Char.targetAirPurifierState),
        (.thermostatMode, .thermostat, Char.targetHeatingCoolingState),
        (.thermostatMode, .heaterCooler, Char.targetHeaterCoolerState),
        (.humidifierMode, .humidifier, Char.targetHumidifierDehumidifierState),
        (.lock, .lock, Char.lockTargetState),
        (.securitySystem, .securitySystem, Char.securitySystemTargetState),
        (.targetPosition, .garageDoor, Char.targetDoorState),
    ])
    func writableValuesMatchTheWriteCodec(capability: Capability, type: DeviceType, characteristic: String) throws {
        guard case let .labels(labels) = HomeKitMapping.codec(for: characteristic) else {
            Issue.record("\(characteristic) has no label codec")
            return
        }
        let writable = try #require(capability.writableValues(on: type))
        #expect(Set(writable) == Set(labels.compactMap(\.self)))
    }

    struct BoolRow: Sendable, CustomTestStringConvertible {
        let characteristic: String
        let capability: Capability
        let hapTrue: JSONValue
        var testDescription: String {
            capability.stringValue
        }
    }

    static let booleans: [BoolRow] = [
        BoolRow(characteristic: Char.swingMode, capability: .oscillate, hapTrue: 1),
        BoolRow(characteristic: Char.carbonMonoxideDetected, capability: .carbonMonoxide, hapTrue: 1),
        BoolRow(characteristic: Char.carbonDioxideDetected, capability: .co2Detected, hapTrue: 1),
        BoolRow(characteristic: Char.statusTampered, capability: .tampered, hapTrue: 1),
        BoolRow(characteristic: Char.statusFault, capability: .fault, hapTrue: 1),
        BoolRow(characteristic: Char.statusLowBattery, capability: .lowBattery, hapTrue: 1),
        BoolRow(characteristic: Char.inUse, capability: .inUse, hapTrue: 1),
        BoolRow(characteristic: Char.obstructionDetected, capability: .obstructionDetected, hapTrue: true),
    ]

    @Test(arguments: booleans)
    func booleansNormalize(_ row: BoolRow) throws {
        let normalize = { (value: JSONValue) in
            HomeKitMapping.normalize(value, characteristic: row.characteristic, capability: row.capability)
        }
        #expect(normalize(1) == true)
        #expect(normalize(0) == false)
        #expect(normalize(true) == true)
        #expect(normalize("x") == .null)
        if row.capability.isWritable {
            #expect(try HomeKitMapping.denormalize(true, capability: row.capability, characteristic: row.characteristic)
                == row.hapTrue)
        }
    }

    @Test(arguments: [
        (Char.rotationSpeed, Capability.fanSpeed, JSONValue.number(35)),
        (Char.targetTemperature, .targetTemperature, 21.5),
        (Char.heatingThresholdTemperature, .heatingThreshold, 18),
        (Char.coolingThresholdTemperature, .coolingThreshold, 26),
        (Char.targetRelativeHumidity, .targetHumidity, 45),
        (Char.relativeHumidityHumidifierThreshold, .humidifierThreshold, 40),
        (Char.relativeHumidityDehumidifierThreshold, .dehumidifierThreshold, 60),
        (Char.carbonMonoxideLevel, .carbonMonoxideLevel, 3),
        (Char.pm25Density, .pm25, 12.5),
        (Char.pm10Density, .pm10, 20),
        (Char.vocDensity, .voc, 310),
    ])
    func numbersPassThrough(characteristic: String, capability: Capability, value: JSONValue) throws {
        #expect(HomeKitMapping.normalize(value, characteristic: characteristic, capability: capability) == value)
        if capability.isWritable {
            #expect(try HomeKitMapping.denormalize(value, capability: capability, characteristic: characteristic)
                == value)
        }
    }

    // MARK: - Heater-Cooler mode (ADR 0034 §5)

    static func heaterCooler(modeWritable: Bool = true) -> HAPAccessorySnapshot {
        HAP.accessory("HC", name: "Heat Pump", [
            HAP.service("SVC", HAPService.heaterCooler, [
                HAP.char(Char.active, 1, writable: true),
                HAP.char(Char.currentHeaterCoolerState, 2),
                HAP.char(Char.targetHeaterCoolerState, 1, writable: modeWritable),
                HAP.char(Char.currentTemperature, 19.5),
            ]),
        ])
    }

    @Test func heaterCoolerOffIsNotWritable() throws {
        let accessory = Self.heaterCooler()
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.type == .heaterCooler)
        #expect(mapped.device.state == [
            "on_off": true, "temperature": 19.5, "thermostat_mode": "heat", "thermostat_state": "heating",
        ])
        let mode = try #require(mapped.binding(for: .thermostatMode))
        #expect(mode.readCharacteristics == [Char.targetHeaterCoolerState])
        #expect(mode.writeCharacteristics == [Char.targetHeaterCoolerState])
        #expect(try HomeKitMapping.writes("cool", for: mode, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.targetHeaterCoolerState, value: 2),
        ])
        #expect(try HomeKitMapping.writes("auto", for: mode, in: accessory).first?.value == 0)
        #expect(throws: HomeKitMappingError.invalidValue(.thermostatMode, "off")) {
            try HomeKitMapping.writes("off", for: mode, in: accessory)
        }
        #expect(!Capability.thermostatMode.validateWrite("off", on: mapped.device.type))
        #expect(Capability.thermostatMode.writableValues(on: mapped.device.type) == ["heat", "cool", "auto"])
    }

    @Test func thermostatOffIsWritable() throws {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.thermostat, [
                HAP.char(Char.targetHeatingCoolingState, 1, writable: true),
                HAP.char(Char.currentHeatingCoolingState, 1),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.state == ["thermostat_mode": "heat", "thermostat_state": "heating"])
        let mode = try #require(mapped.binding(for: .thermostatMode))
        #expect(try HomeKitMapping.writes("off", for: mode, in: accessory).first?.value == 0)
        #expect(mapped.binding(for: .thermostatState)?.writeCharacteristics == [])
    }

    // MARK: - Step snapping and clamping (ADR 0034 §6)

    @Test(arguments: [
        (JSONValue.number(0), JSONValue.number(0)), (10, 0), (20, 33.3), (33.3, 33.3), (50, 66.6), (70, 66.6),
        (90, 100), (99.9, 100), (100, 100), (150, 100), (-5, 0),
    ])
    func threeSpeedFanSnapsToItsStep(requested: JSONValue, written: JSONValue) throws {
        let steps = HAPMetadata(minValue: 0, maxValue: 100, stepValue: 33.3, units: "percentage")
        #expect(try HomeKitMapping.denormalize(
            requested,
            capability: .fanSpeed,
            characteristic: Char.rotationSpeed,
            metadata: steps
        ) == written)
    }

    @Test func setPointsSnapAndClampToMetadata() throws {
        let thermostat = HAPMetadata(minValue: 10, maxValue: 38, stepValue: 0.5, units: "celsius")
        let write = { (value: JSONValue) in
            try HomeKitMapping.denormalize(
                value,
                capability: .targetTemperature,
                characteristic: Char.targetTemperature,
                metadata: thermostat
            )
        }
        #expect(try write(21.3) == 21.5)
        #expect(try write(21.2) == 21)
        #expect(try write(5) == 10)
        #expect(try write(45) == 38)
        let tenths = HAPMetadata(minValue: 0, maxValue: 25, stepValue: 0.1)
        #expect(try HomeKitMapping.denormalize(
            21.34,
            capability: .heatingThreshold,
            characteristic: Char.heatingThresholdTemperature,
            metadata: tenths
        ) == 21.3)
        #expect(try HomeKitMapping.denormalize(
            21.34,
            capability: .heatingThreshold,
            characteristic: Char.heatingThresholdTemperature
        ) == 21.34)
        #expect(throws: HomeKitMappingError.invalidValue(.heatingThreshold, "21")) {
            try HomeKitMapping.denormalize(
                "21",
                capability: .heatingThreshold,
                characteristic: Char.heatingThresholdTemperature
            )
        }
    }

    @Test func snapRules() {
        #expect(HomeKitMapping.snap(60.4, characteristic: Char.brightness, metadata: nil) == 60)
        #expect(HomeKitMapping.snap(60.4, characteristic: Char.rotationSpeed, metadata: nil) == 60.4)
        #expect(HomeKitMapping.snap(7, characteristic: Char.rotationSpeed, metadata: HAPMetadata(stepValue: 5)) == 5)
        #expect(HomeKitMapping.snap(
            12,
            characteristic: Char.rotationSpeed,
            metadata: HAPMetadata(minValue: 2, maxValue: 30, stepValue: 4)
        ) == 14)
        #expect(HomeKitMapping.snap(3, characteristic: Char.rotationSpeed, metadata: HAPMetadata(stepValue: 0)) == 3)
    }

    @Test func snappedFanWriteThroughTheBinding() throws {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.fanV2, [
                HAP.char(Char.active, 1, writable: true),
                HAP.char(
                    Char.rotationSpeed,
                    33.3,
                    metadata: HAPMetadata(minValue: 0, maxValue: 100, stepValue: 33.3),
                    writable: true
                ),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.state == ["on_off": true, "fan_speed": 33.3])
        let speed = try #require(mapped.binding(for: .fanSpeed))
        #expect(try HomeKitMapping.writes(70, for: speed, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.rotationSpeed, value: 66.6),
        ])
    }

    // MARK: - Per-device writability (D-113)

    @Test func readOnlyImplementationReadsReadOnly() throws {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.fan, [
                HAP.char(Char.on, true, writable: true),
                HAP.char(Char.rotationSpeed, 50, writable: false),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.capabilities == [.onOff, .fanSpeed])
        #expect(mapped.device.state == ["on_off": true, "fan_speed": 50])
        #expect(mapped.isWritable(.onOff))
        #expect(!mapped.isWritable(.fanSpeed))
        #expect(!mapped.isWritable(.brightness))
        #expect(mapped.readOnlyCapabilities == [.fanSpeed])
        let speed = try #require(mapped.binding(for: .fanSpeed))
        #expect(speed.readCharacteristics == [Char.rotationSpeed])
        #expect(speed.writeCharacteristics.isEmpty)
        #expect(throws: HomeKitMappingError.notWritable(.fanSpeed)) {
            try HomeKitMapping.writes(30, for: speed, in: accessory)
        }
    }

    @Test func readOnlyCapabilitiesNeverWrite() throws {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.heaterCooler, [
                HAP.char(Char.currentHeaterCoolerState, 1, writable: true),
                HAP.char(Char.currentTemperature, 20, writable: true),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.readOnlyCapabilities.isEmpty)
        #expect(mapped.bindings.flatMap(\.writeCharacteristics).isEmpty)
    }

    @Test func colorLightWritesOnlyItsWritableComponents() throws {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.light, [
                HAP.char(Char.on, true, writable: true),
                HAP.char(Char.brightness, 40, writable: false),
                HAP.char(Char.hue, 30, writable: true),
                HAP.char(Char.saturation, 20, writable: true),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        let color = try #require(mapped.binding(for: .colorHSB))
        #expect(color.readCharacteristics == [Char.hue, Char.saturation, Char.brightness])
        #expect(color.writeCharacteristics == [Char.hue, Char.saturation])
        #expect(mapped.readOnlyCapabilities == [.brightness])
    }
}
