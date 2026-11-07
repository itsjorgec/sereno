import DeviceKit
import FlowEngine
import Testing

/// ADR 0025 §1: every service in the table → `DeviceType` + capability list (ADR order, then `custom`).
@Suite("HomeKitMapping service table")
struct HomeKitServiceTableTests {
    typealias Char = HAPCharacteristic

    struct Row: Sendable, CustomTestStringConvertible {
        let label: String
        let service: String
        let characteristics: [String]
        let type: DeviceType
        let capabilities: [Capability]
        var testDescription: String {
            label
        }
    }

    static let vendorService = "E863F007-079E-48FF-8F27-9C2605A29F52"
    static let vendorCharacteristic = "E863F10D-079E-48FF-8F27-9C2605A29F52"

    static let rows: [Row] = [
        Row(
            label: "light", service: HAPService.light,
            characteristics: [Char.name, Char.saturation, Char.hue, Char.colorTemperature, Char.brightness, Char.on],
            type: .light, capabilities: [.onOff, .brightness, .colorTemperature, .colorHSB]
        ),
        Row(
            label: "switch",
            service: HAPService.switch,
            characteristics: [Char.on],
            type: .switch,
            capabilities: [.onOff]
        ),
        Row(
            label: "outlet", service: HAPService.outlet, characteristics: [Char.outletInUse, Char.on],
            type: .outlet, capabilities: [.onOff, .powerState]
        ),
        Row(
            label: "fan", service: HAPService.fan, characteristics: [Char.on, Char.rotationSpeed],
            type: .fan, capabilities: [.onOff, .fanSpeed]
        ),
        Row(
            label: "fan v2", service: HAPService.fanV2,
            characteristics: [
                Char.swingMode,
                Char.targetFanState,
                Char.rotationDirection,
                Char.active,
                Char.rotationSpeed,
            ],
            type: .fan, capabilities: [.onOff, .fanSpeed, .fanDirection, .oscillate, .fanMode]
        ),
        Row(
            label: "lock", service: HAPService.lock, characteristics: [Char.lockTargetState, Char.lockCurrentState],
            type: .lock, capabilities: [.lock]
        ),
        Row(
            label: "garage door", service: HAPService.garageDoor,
            characteristics: [Char.currentDoorState, Char.targetDoorState, Char.obstructionDetected],
            type: .garageDoor, capabilities: [.targetPosition, .currentPosition, .obstructionDetected]
        ),
        Row(
            label: "window covering", service: HAPService.windowCovering,
            characteristics: [Char.currentPosition, Char.targetPosition, Char.positionState, Char.obstructionDetected],
            type: .windowCovering,
            capabilities: [.position, .percentOpen, .positionState, .obstructionDetected]
        ),
        Row(
            label: "door", service: HAPService.door, characteristics: [Char.currentPosition, Char.targetPosition],
            type: .door, capabilities: [.position, .percentOpen]
        ),
        Row(
            label: "window", service: HAPService.window, characteristics: [Char.currentPosition, Char.targetPosition],
            type: .window, capabilities: [.position, .percentOpen]
        ),
        Row(
            label: "thermostat", service: HAPService.thermostat,
            characteristics: [
                Char.currentHeatingCoolingState, Char.targetHeatingCoolingState, Char.currentTemperature,
                Char.targetTemperature, Char.currentRelativeHumidity, Char.active, Char.heatingThresholdTemperature,
                Char.coolingThresholdTemperature, Char.targetRelativeHumidity,
            ],
            type: .thermostat,
            capabilities: [
                .temperature, .humidity, .targetTemperature, .thermostatMode, .thermostatState, .heatingThreshold,
                .coolingThreshold, .targetHumidity, .custom(Char.active),
            ]
        ),
        Row(
            label: "temperature", service: HAPService.temperature, characteristics: [Char.currentTemperature],
            type: .sensor, capabilities: [.temperature]
        ),
        Row(
            label: "humidity", service: HAPService.humidity, characteristics: [Char.currentRelativeHumidity],
            type: .sensor, capabilities: [.humidity]
        ),
        Row(
            label: "motion", service: HAPService.motion, characteristics: [Char.statusLowBattery, Char.motionDetected],
            type: .sensor, capabilities: [.motion, .lowBattery]
        ),
        Row(
            label: "contact", service: HAPService.contact, characteristics: [Char.contactSensorState],
            type: .sensor, capabilities: [.contact]
        ),
        Row(
            label: "occupancy", service: HAPService.occupancy, characteristics: [Char.occupancyDetected],
            type: .sensor, capabilities: [.occupancy]
        ),
        Row(
            label: "leak",
            service: HAPService.leak,
            characteristics: [Char.leakDetected],
            type: .sensor,
            capabilities: [.leak]
        ),
        Row(
            label: "smoke", service: HAPService.smoke, characteristics: [Char.smokeDetected],
            type: .sensor, capabilities: [.smoke]
        ),
        Row(
            label: "carbon dioxide", service: HAPService.carbonDioxide, characteristics: [Char.carbonDioxideLevel],
            type: .sensor, capabilities: [.co2]
        ),
        Row(
            label: "carbon monoxide", service: HAPService.carbonMonoxide,
            characteristics: [
                Char.carbonMonoxideLevel,
                Char.carbonMonoxideDetected,
                Char.statusTampered,
                Char.statusFault,
            ],
            type: .sensor, capabilities: [.carbonMonoxide, .carbonMonoxideLevel, .tampered, .fault]
        ),
        Row(
            label: "carbon dioxide alarm", service: HAPService.carbonDioxide,
            characteristics: [Char.carbonDioxideLevel, Char.carbonDioxideDetected],
            type: .sensor, capabilities: [.co2, .co2Detected]
        ),
        Row(
            label: "air quality", service: HAPService.airQuality,
            characteristics: [
                Char.vocDensity,
                Char.pm10Density,
                Char.pm25Density,
                Char.carbonDioxideLevel,
                Char.airQuality,
            ],
            type: .sensor, capabilities: [.airQuality, .co2, .pm25, .pm10, .voc]
        ),
        Row(
            label: "light sensor", service: HAPService.lightSensor, characteristics: [Char.currentAmbientLightLevel],
            type: .sensor, capabilities: [.lightLevel]
        ),
        Row(
            label: "stateless switch", service: HAPService.statelessProgrammableSwitch,
            characteristics: [Char.serviceLabelIndex, Char.programmableSwitchEvent],
            type: .button, capabilities: [.button]
        ),
        Row(
            label: "doorbell", service: HAPService.doorbell, characteristics: [Char.programmableSwitchEvent],
            type: .doorbell, capabilities: [.button]
        ),
        Row(
            label: "battery alone", service: HAPService.battery,
            characteristics: [Char.chargingState, Char.batteryLevel, Char.statusLowBattery],
            type: .sensor, capabilities: [.battery, .lowBattery, .custom(Char.chargingState)]
        ),
        Row(
            label: "humidifier", service: HAPService.humidifier,
            characteristics: [
                Char.currentHumidifierDehumidifierState, Char.targetHumidifierDehumidifierState,
                Char.relativeHumidityDehumidifierThreshold, Char.relativeHumidityHumidifierThreshold,
                Char.currentRelativeHumidity, Char.active, Char.rotationSpeed,
            ],
            type: .humidifier,
            capabilities: [
                .onOff, .humidity, .fanSpeed, .humidifierThreshold, .dehumidifierThreshold, .humidifierMode,
                .humidifierState,
            ]
        ),
        Row(
            label: "air purifier", service: HAPService.airPurifier,
            characteristics: [Char.targetAirPurifierState, Char.rotationSpeed, Char.active, Char.swingMode],
            type: .airPurifier, capabilities: [.onOff, .fanSpeed, .oscillate, .fanMode]
        ),
        Row(
            label: "heater-cooler", service: HAPService.heaterCooler,
            characteristics: [
                Char.currentHeaterCoolerState, Char.targetHeaterCoolerState, Char.currentTemperature, Char.active,
                Char.heatingThresholdTemperature, Char.coolingThresholdTemperature, Char.rotationSpeed,
            ],
            type: .heaterCooler,
            capabilities: [
                .onOff, .temperature, .fanSpeed, .thermostatMode, .thermostatState, .heatingThreshold,
                .coolingThreshold,
            ]
        ),
        Row(
            label: "valve", service: HAPService.valve, characteristics: [Char.inUse, Char.active],
            type: .valve, capabilities: [.onOff, .inUse]
        ),
        Row(
            label: "irrigation system", service: HAPService.irrigationSystem,
            characteristics: [Char.inUse, Char.active, Char.statusFault],
            type: .valve, capabilities: [.onOff, .fault, .inUse]
        ),
        Row(
            label: "faucet", service: HAPService.faucet, characteristics: [Char.active],
            type: .valve, capabilities: [.onOff]
        ),
        Row(
            label: "security system", service: HAPService.securitySystem,
            characteristics: [Char.securitySystemTargetState, Char.securitySystemCurrentState, Char.statusTampered],
            type: .securitySystem, capabilities: [.securitySystem, .tampered]
        ),
        Row(
            label: "vendor service", service: vendorService, characteristics: [vendorCharacteristic],
            type: .unknown, capabilities: [.custom(vendorCharacteristic)]
        ),
    ]

    @Test(arguments: rows)
    func serviceMapsToTypeAndCapabilities(_ row: Row) throws {
        let accessory = HAP.accessory([
            HAP.information,
            HAP.service("SVC", row.service, row.characteristics.map { HAP.char($0) }),
        ])
        let devices = HomeKitMapping.devices(from: accessory)
        let device = try #require(devices.first)
        #expect(devices.count == 1)
        #expect(device.type == row.type)
        #expect(device.capabilities == row.capabilities)
        #expect(HAPService.deviceType(forService: row.service.lowercased()) == row.type)
    }

    @Test func serviceLookupHelpers() {
        #expect(HAPService.isInformational(HAPService.accessoryInformation.lowercased()))
        #expect(HAPService.isInformational(HAPService.threadTransport))
        #expect(!HAPService.isInformational(HAPService.light))
        #expect(HAPService.label(forService: HAPService.motion) == "Motion")
        #expect(HAPService.label(forService: Self.vendorService) == nil)
        #expect(HAPService.deviceType(forService: Self.vendorService) == .unknown)
        #expect(HAPService.isInformational(HAPService.wiFiRouter))
        #expect(HAPService.isInformational(HAPService.wiFiSatellite.lowercased()))
        #expect(HAPService.label(forService: HAPService.airPurifier) == "Air Purifier")
        #expect(HAPService.label(forService: HAPService.heaterCooler) == "Heater-Cooler")
        #expect(HAPService.label(forService: HAPService.valve) == "Valve")
        #expect(HAPService.label(forService: HAPService.irrigationSystem) == "Irrigation")
        #expect(HAPService.label(forService: HAPService.faucet) == "Faucet")
        #expect(HAPService.label(forService: HAPService.securitySystem) == "Security System")
    }

    /// Wi-Fi Router and Satellite never become devices (ADR 0034 §4, D-113).
    @Test func wiFiRouterAndSatelliteAreNotDevices() {
        let accessory = HAP.accessory([
            HAP.information,
            HAP.service("SVC-R", HAPService.wiFiRouter, [HAP.char("0000020B-0000-1000-8000-0026BB765291", 1)]),
            HAP.service("SVC-S", HAPService.wiFiSatellite, [HAP.char("0000021E-0000-1000-8000-0026BB765291", 1)]),
        ])
        #expect(HomeKitMapping.devices(from: accessory).isEmpty)
    }

    @Test func characteristicContextMatters() {
        #expect(HomeKitMapping.capability(forCharacteristic: Char.on, in: HAPService.light) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.on.lowercased(), in: HAPService.outlet) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: HAPService.fanV2) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: HAPService.thermostat) == nil)
        for service in [
            HAPService.heaterCooler, HAPService.airPurifier, HAPService.valve, HAPService.irrigationSystem,
            HAPService.faucet, HAPService.humidifier,
        ] {
            #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: service) == .onOff)
        }
        let television = "000000D8-0000-1000-8000-0026BB765291" // 0xD8 Television: its Active stays custom
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: television) == nil)
        #expect(
            HomeKitMapping.capability(forCharacteristic: Char.targetDoorState, in: HAPService.garageDoor.lowercased())
                == .targetPosition
        )
        #expect(HomeKitMapping.capability(forCharacteristic: Char.targetDoorState, in: HAPService.door) == nil)
        #expect(
            HomeKitMapping
                .capability(forCharacteristic: Char.targetPosition, in: HAPService.windowCovering) == .position
        )
        #expect(HomeKitMapping.capability(forCharacteristic: Char.targetPosition, in: HAPService.garageDoor) == nil)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.currentPosition, in: HAPService.garageDoor) == nil)
        #expect(HomeKitMapping.capability(forCharacteristic: Self.vendorCharacteristic, in: HAPService.light) == nil)
    }

    /// The fixture lamp (`Fixtures/devices.json`) is what a real Lightbulb with On/Brightness/Color
    /// Temperature produces.
    @Test func lampMatchesFixtureShape() throws {
        let device = try #require(HomeKitMapping.devices(from: HAP.lamp()).first)
        #expect(device.type == .light)
        #expect(device.capabilities.map(\.stringValue) == ["on_off", "brightness", "color_temperature"])
        #expect(device.state == ["on_off": true, "brightness": 60, "color_temperature": 2703])
        #expect(device.name == "Lamp")
        #expect(device.room == "Living Room")
        #expect(device.backend == "homekit")
        #expect(device.id == DeviceID(backend: "homekit", accessory: "LAMP", service: "SVC-LIGHT"))
    }
}
