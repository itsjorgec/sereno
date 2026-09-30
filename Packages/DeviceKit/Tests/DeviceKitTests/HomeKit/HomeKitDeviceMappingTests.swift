import DeviceKit
import FlowEngine
import Testing

/// ADR 0025 §1: accessory → devices (ids, names, battery folding, `custom` fallback, bindings, writes).
@Suite("HomeKitMapping devices")
struct HomeKitDeviceMappingTests {
    typealias Char = HAPCharacteristic

    static let sensor = HAP.accessory("SENSOR", name: "Hallway", [
        HAP.information,
        HAP.service("SVC-MOTION", HAPService.motion, name: "Hallway", [HAP.char(Char.motionDetected, true)]),
        HAP.service("SVC-LUX", HAPService.lightSensor, [HAP.char(Char.currentAmbientLightLevel, 12.5)]),
        HAP.service(
            "SVC-BAT",
            HAPService.battery,
            [HAP.char(Char.batteryLevel, 87), HAP.char(Char.statusLowBattery, 0)]
        ),
    ])

    @Test func twoServicesBecomeTwoDevicesWithDistinctIdsAndNames() {
        let devices = HomeKitMapping.devices(from: Self.sensor)
        #expect(devices.map(\.id.rawValue) == ["homekit:SENSOR:SVC-MOTION", "homekit:SENSOR:SVC-LUX"])
        #expect(devices.map(\.name) == ["Hallway · Motion", "Hallway · Light Level"])
        #expect(devices.map(\.room) == ["Hall", "Hall"])
        #expect(devices[0].capabilities == [.motion, .battery, .custom(Char.statusLowBattery)])
        #expect(devices[0].state == ["motion": true, "battery": 87, "custom(\(Char.statusLowBattery))": 0])
        #expect(devices[1].capabilities == [.lightLevel, .battery, .custom(Char.statusLowBattery)])
        #expect(devices[1].state["light_level"] == 12.5)
    }

    @Test func customBackendIdAndUnreachableAccessory() {
        var accessory = HAP.lamp()
        accessory.isReachable = false
        let device = HomeKitMapping.devices(from: accessory, backend: "test").first
        #expect(device?.id.rawValue == "test:LAMP:SVC-LIGHT")
        #expect(device?.backend == "test")
        #expect(device?.reachable == false)
    }

    @Test func sameTypeServicesKeepTheirOwnNames() {
        let strip = HAP.accessory("STRIP", name: "Power Strip", [
            HAP.service("OUT-1", HAPService.outlet, name: "Outlet 1", [HAP.char(Char.on, true)]),
            HAP.service("OUT-2", HAPService.outlet, name: "Outlet 2", [HAP.char(Char.on, false)]),
        ])
        let devices = HomeKitMapping.devices(from: strip)
        #expect(devices.map(\.name) == ["Outlet 1", "Outlet 2"])
        #expect(Set(devices.map(\.id)).count == 2)
    }

    @Test func distinctServiceNamesAreNotSuffixed() {
        let combo = HAP.accessory("COMBO", name: "Fan Light", [
            HAP.service("S-FAN", HAPService.fan, name: "Ceiling Fan", [HAP.char(Char.on, true)]),
            HAP.service("S-LIGHT", HAPService.light, name: "", [HAP.char(Char.on, false)]),
            HAP.service("S-VENDOR", "E863F007-079E-48FF-8F27-9C2605A29F52", [HAP.char("E863F10D-0000", 1)]),
        ])
        let devices = HomeKitMapping.devices(from: combo)
        #expect(devices.map(\.name) == ["Ceiling Fan", "Fan Light · Light", "Fan Light"])
        #expect(devices.map(\.type) == [.fan, .light, .unknown])
    }

    @Test func informationalAndEmptyServicesAreSkipped() {
        let accessory = HAP.accessory([
            HAP.information,
            HAP.service("SVC-LABEL", HAPService.serviceLabel, [HAP.char("000000CD-0000-1000-8000-0026BB765291", 1)]),
            HAP.service("SVC-EMPTY", HAPService.switch, [HAP.char(Char.name, "Only a name")]),
            HAP.service(
                "SVC-WO",
                HAPService.windowCovering,
                [HAP.char(Char.holdPosition, .null, readable: false, notifies: false)]
            ),
            HAP.service("SVC-LM", HAPService.lockManagement, [HAP.char("00000037-0000-1000-8000-0026BB765291", "1.0")]),
            HAP.service("SVC-FW", HAPService.firmwareUpdate, [HAP.char("00000234-0000-1000-8000-0026BB765291", 0)]),
            HAP.service("SVC-IN", HAPService.inputSource, [HAP.char("000000E6-0000-1000-8000-0026BB765291", 3)]),
        ])
        #expect(HomeKitMapping.devices(from: accessory).isEmpty)
        #expect(HAPService.isInformational(HAPService.lockManagement))
    }

    @Test func batteryOnlyAccessoryIsItsOwnSensor() {
        let accessory = HAP.accessory("BAT", name: "Remote", [
            HAP.information,
            HAP.service("SVC-BAT", HAPService.battery, [HAP.char(Char.batteryLevel, 40)]),
        ])
        let device = HomeKitMapping.devices(from: accessory).first
        #expect(device?.type == .sensor)
        #expect(device?.name == "Remote")
        #expect(device?.state == ["battery": 40])
    }

    @Test func unmappedCharacteristicIsCustomAndReadable() throws {
        let vendor = "E863F10D-079E-48FF-8F27-9C2605A29F52"
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.switch, [
                HAP.char(Char.on, true, writable: true),
                HAP.char(vendor.lowercased(), 1234.5),
                HAP.char(Char.statusLowBattery, 1, readable: false, notifies: true),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        let custom = Capability.custom(vendor)
        #expect(mapped.device.capabilities == [.onOff, custom, .custom(Char.statusLowBattery)])
        #expect(mapped.device.value(of: custom) == 1234.5)
        let binding = try #require(mapped.binding(for: custom))
        #expect(binding.readCharacteristics == [vendor])
        #expect(binding.writeCharacteristics.isEmpty)
        #expect(HomeKitMapping.value(of: binding, in: accessory) == 1234.5)
        #expect(mapped.binding(for: .brightness) == nil)
        #expect(throws: HomeKitMappingError.notWritable(custom)) {
            try HomeKitMapping.writes(1, for: binding, in: accessory)
        }
    }

    @Test func hueWithoutSaturationStaysCustom() {
        let accessory = HAP.accessory([
            HAP.service("SVC", HAPService.light, [HAP.char(Char.on, true), HAP.char(Char.hue, 30)]),
        ])
        #expect(HomeKitMapping.devices(from: accessory).first?.capabilities == [.onOff, .custom(Char.hue)])
    }

    @Test func colorLightBindsHueSaturationBrightness() throws {
        let accessory = HAP.accessory("BULB", name: "Bedroom Lamp", [
            HAP.service("SVC", HAPService.light, [
                HAP.char(Char.on, false), HAP.char(Char.brightness, 40), HAP.char(Char.hue, 30), HAP.char(
                    Char.saturation,
                    20
                ),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.capabilities == [.onOff, .brightness, .colorHSB])
        #expect(mapped.device.value(of: .colorHSB) == ["h": 30, "s": 20, "b": 40])
        let color = try #require(mapped.binding(for: .colorHSB))
        #expect(color.readCharacteristics == [Char.hue, Char.saturation, Char.brightness])
        #expect(try HomeKitMapping.writes(["h": 120, "s": 50], for: color, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.hue, value: 120),
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.saturation, value: 50),
        ])
        #expect(try HomeKitMapping.writes(["h": 120, "s": 50, "b": 70], for: color, in: accessory).count == 3)
    }

    @Test func colorLightWithoutBrightnessReportsFullBrightness() {
        let accessory = HAP.accessory([
            HAP.service(
                "SVC",
                HAPService.light,
                [HAP.char(Char.on, true), HAP.char(Char.hue, 30), HAP.char(Char.saturation, 20)]
            ),
        ])
        #expect(HomeKitMapping.devices(from: accessory).first?.value(of: .colorHSB) == ["h": 30, "s": 20, "b": 100])
    }

    @Test func lockReadsCurrentAndWritesTarget() throws {
        let accessory = HAP.accessory("DOOR", name: "Front Door", [
            HAP.service(
                "SVC",
                HAPService.lock,
                [HAP.char(Char.lockTargetState, 1), HAP.char(Char.lockCurrentState, 2)]
            ),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.state == ["lock": "jammed"])
        let lock = try #require(mapped.binding(for: .lock))
        #expect(lock.readCharacteristics == [Char.lockCurrentState])
        #expect(lock.writeCharacteristics == [Char.lockTargetState])
        #expect(try HomeKitMapping.writes("unsecured", for: lock, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.lockTargetState, value: 0),
        ])
    }

    @Test func lockWithOnlyOneStateCharacteristic() throws {
        let readOnly = HAP.accessory([HAP.service("SVC", HAPService.lock, [HAP.char(Char.lockCurrentState, 1)])])
        let binding = try #require(HomeKitMapping.mappedDevices(from: readOnly).first?.binding(for: .lock))
        #expect(binding.writeCharacteristics.isEmpty)
        #expect(throws: HomeKitMappingError.notWritable(.lock)) {
            try HomeKitMapping.writes("secured", for: binding, in: readOnly)
        }
        let targetOnly = HAP.accessory([HAP.service("SVC", HAPService.lock, [HAP.char(Char.lockTargetState, 1)])])
        let device = HomeKitMapping.devices(from: targetOnly).first
        #expect(device?.state == ["lock": "secured"])
    }

    @Test func writesUseCharacteristicMetadata() throws {
        let lamp = HAP.lamp()
        let mapped = try #require(HomeKitMapping.mappedDevices(from: lamp).first)
        let temperature = try #require(mapped.binding(for: .colorTemperature))
        #expect(try HomeKitMapping.writes(1000, for: temperature, in: lamp) == [
            HAPWrite(serviceUUID: "SVC-LIGHT", characteristicType: Char.colorTemperature, value: 454),
        ])
        let onOff = try #require(mapped.binding(for: .onOff))
        #expect(try HomeKitMapping.writes(false, for: onOff, in: lamp).first?.value == false)
        #expect(throws: HomeKitMappingError.invalidValue(.onOff, 3)) {
            try HomeKitMapping.writes(3, for: onOff, in: lamp)
        }
    }

    @Test func missingServiceOrCharacteristicReadsNull() {
        let binding = HAPBinding(
            capability: .brightness,
            serviceUUID: "GONE",
            readCharacteristics: [Char.brightness],
            writeCharacteristics: [Char.brightness]
        )
        #expect(HomeKitMapping.value(of: binding, in: HAP.lamp()) == .null)
        var moved = binding
        moved.serviceUUID = "SVC-LIGHT"
        moved.readCharacteristics = [Char.hue]
        #expect(HomeKitMapping.value(of: moved, in: HAP.lamp()) == .null)
        #expect(throws: Never.self) {
            try HomeKitMapping.writes(10, for: binding, in: HAP.lamp())
        }
    }

    @Test func unknownAirQualityIsOmittedFromState() {
        let accessory = HAP.accessory([
            HAP.service(
                "SVC",
                HAPService.airQuality,
                [HAP.char(Char.airQuality, 0), HAP.char(Char.carbonDioxideLevel, 612)]
            ),
        ])
        let device = HomeKitMapping.devices(from: accessory).first
        #expect(device?.capabilities == [.airQuality, .co2])
        #expect(device?.state == ["co2": 612])
    }

    @Test func garageDoorUsesPositionEnums() throws {
        let accessory = HAP.accessory("GARAGE", name: "Garage", [
            HAP.service("SVC", HAPService.garageDoor, [
                HAP.char(Char.currentDoorState, 1), HAP.char(Char.targetDoorState, 1), HAP.char(
                    Char.obstructionDetected,
                    false
                ),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.state == [
            "target_position": "closed", "current_position": "closed", "custom(\(Char.obstructionDetected))": false,
        ])
        let target = try #require(mapped.binding(for: .targetPosition))
        #expect(try HomeKitMapping.writes("open", for: target, in: accessory).first?.value == 0)
        #expect(mapped.binding(for: .currentPosition)?.writeCharacteristics == [])
    }
}
