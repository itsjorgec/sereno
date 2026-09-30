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

    static let coObstruction = "00000069-0000-1000-8000-0026BB765291" // 0x69 Carbon Monoxide Detected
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
            type: .fan, capabilities: [.onOff, .custom(Char.rotationSpeed)]
        ),
        Row(
            label: "fan v2", service: HAPService.fanV2, characteristics: [Char.active, Char.rotationSpeed],
            type: .fan, capabilities: [.onOff, .custom(Char.rotationSpeed)]
        ),
        Row(
            label: "lock", service: HAPService.lock, characteristics: [Char.lockTargetState, Char.lockCurrentState],
            type: .lock, capabilities: [.lock]
        ),
        Row(
            label: "garage door", service: HAPService.garageDoor,
            characteristics: [Char.currentDoorState, Char.targetDoorState, Char.obstructionDetected],
            type: .garageDoor, capabilities: [.targetPosition, .currentPosition, .custom(Char.obstructionDetected)]
        ),
        Row(
            label: "window covering", service: HAPService.windowCovering,
            characteristics: [Char.currentPosition, Char.targetPosition, Char.positionState],
            type: .windowCovering,
            capabilities: [.custom(Char.currentPosition), .custom(Char.targetPosition), .custom(Char.positionState)]
        ),
        Row(
            label: "door", service: HAPService.door, characteristics: [Char.currentPosition, Char.targetPosition],
            type: .door, capabilities: [.custom(Char.currentPosition), .custom(Char.targetPosition)]
        ),
        Row(
            label: "window", service: HAPService.window, characteristics: [Char.currentPosition, Char.targetPosition],
            type: .window, capabilities: [.custom(Char.currentPosition), .custom(Char.targetPosition)]
        ),
        Row(
            label: "thermostat", service: HAPService.thermostat,
            characteristics: [
                Char.currentHeatingCoolingState, Char.targetHeatingCoolingState, Char.currentTemperature,
                Char.targetTemperature, Char.currentRelativeHumidity, Char.active,
            ],
            type: .thermostat,
            capabilities: [
                .temperature, .humidity, .custom(Char.currentHeatingCoolingState),
                .custom(Char.targetHeatingCoolingState), .custom(Char.targetTemperature), .custom(Char.active),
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
            type: .sensor, capabilities: [.motion, .custom(Char.statusLowBattery)]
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
            label: "carbon monoxide", service: HAPService.carbonMonoxide, characteristics: [coObstruction],
            type: .sensor, capabilities: [.custom(coObstruction)]
        ),
        Row(
            label: "air quality", service: HAPService.airQuality,
            characteristics: [Char.carbonDioxideLevel, Char.airQuality],
            type: .sensor, capabilities: [.airQuality, .co2]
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
            type: .sensor, capabilities: [.battery, .custom(Char.chargingState), .custom(Char.statusLowBattery)]
        ),
        Row(
            label: "humidifier", service: HAPService.humidifier,
            characteristics: [Char.relativeHumidityHumidifierThreshold, Char.currentRelativeHumidity, Char.active],
            type: .humidifier, capabilities: [.onOff, .humidity, .custom(Char.relativeHumidityHumidifierThreshold)]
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
    }

    @Test func characteristicContextMatters() {
        #expect(HomeKitMapping.capability(forCharacteristic: Char.on, in: HAPService.light) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.on.lowercased(), in: HAPService.outlet) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: HAPService.fanV2) == .onOff)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.active, in: HAPService.thermostat) == nil)
        #expect(
            HomeKitMapping.capability(forCharacteristic: Char.targetDoorState, in: HAPService.garageDoor.lowercased())
                == .targetPosition
        )
        #expect(HomeKitMapping.capability(forCharacteristic: Char.targetDoorState, in: HAPService.door) == nil)
        #expect(HomeKitMapping.capability(forCharacteristic: Char.targetPosition, in: HAPService.windowCovering) == nil)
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
