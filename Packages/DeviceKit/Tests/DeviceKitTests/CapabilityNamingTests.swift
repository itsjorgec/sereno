import DeviceKit
import FlowEngine
import Foundation
@testable import SimulatedBackend
import Testing

/// D-71: HomeKit's own names for unmapped characteristics, from the adapter's choice to the device model.
@Suite("Capability names")
struct CapabilityNamingTests {
    typealias Char = HAPCharacteristic
    /// An Apple-form id no capability maps (ADR 0034 took 0x0D for Cooling Threshold Temperature).
    static let elevation = "0000021D-0000-1000-8000-0026BB765291"
    static let voltage = "E863F10A-079E-48FF-8F27-9C2605A29F52"

    @Test("the localized description wins, trimmed; the manufacturer description is the fallback")
    func namingChoice() {
        typealias Naming = HomeKitCharacteristicNaming
        #expect(Naming.name(localizedDescription: "  Elevation\n", manufacturerDescription: "Height") == "Elevation")
        #expect(Naming.name(localizedDescription: nil, manufacturerDescription: " Voltage ") == "Voltage")
        #expect(Naming.name(localizedDescription: "   ", manufacturerDescription: "Voltage") == "Voltage")
        #expect(Naming.name(localizedDescription: "", manufacturerDescription: "") == nil)
        #expect(Naming.name(localizedDescription: nil, manufacturerDescription: nil) == nil)
    }

    @Test("a description that is only the type UUID is not a name")
    func uuidIsNotAName() {
        let name = HomeKitCharacteristicNaming.name(
            localizedDescription: Self.voltage.lowercased(),
            manufacturerDescription: "Voltage"
        )
        #expect(name == "Voltage")
        #expect(HomeKitCharacteristicNaming
            .name(localizedDescription: Self.voltage, manufacturerDescription: nil) == nil)
    }

    @Test("displayName(in:) reads the backend's name by slug, else the D-43 fallback")
    func displayNameInNames() {
        let custom = Capability.custom(Self.elevation)
        let names = ["custom(\(Self.elevation))": "Elevation", "brightness": "Level", "custom(X)": "  "]
        #expect(custom.displayName(in: names) == "Elevation")
        #expect(custom.displayName(in: [:]) == "Characteristic 0000021D")
        #expect(Capability.custom("X").displayName(in: names) == Capability.custom("X").displayName)
        #expect(Capability.brightness.displayName(in: names) == "Level")
        #expect(Capability.onOff.displayName(in: names) == "On / off")
    }

    @Test("Device carries names through Codable; none encodes no key")
    func deviceCodable() throws {
        var device = Device(
            id: DeviceID(backend: "homekit", accessory: "A", service: "S"),
            backend: "homekit",
            name: "Weather",
            room: nil,
            type: .sensor,
            capabilities: [.temperature, .custom(Self.elevation)],
            reachable: true,
            lastSeen: nil,
            state: [:]
        )
        #expect(device.capabilityNames.isEmpty)
        let plain = try #require(try String(bytes: JSONEncoder().encode(device), encoding: .utf8))
        #expect(!plain.contains("capability_names"))
        #expect(try JSONDecoder().decode(Device.self, from: Data(plain.utf8)) == device)

        device.capabilityNames = ["custom(\(Self.elevation))": "Elevation"]
        let decoded = try JSONDecoder().decode(Device.self, from: JSONEncoder().encode(device))
        #expect(decoded == device)
        #expect(decoded.displayName(of: .custom(Self.elevation)) == "Elevation")
        #expect(decoded.displayName(of: .temperature) == "Temperature")
    }

    @Test("the mapping records names of custom characteristics only")
    func mappingRecordsCustomNames() {
        let accessory = HAP.accessory("WX", name: "Weather", [
            HAP.information,
            HAP.service("SVC-T", HAPService.temperature, [
                HAP.char(Char.currentTemperature, 12, name: "Current Temperature"),
                HAP.char(Self.elevation, 180, name: "Elevation"),
                HAP.char(Self.voltage, 3.1, name: "Voltage"),
                HAP.char("E863F10B-079E-48FF-8F27-9C2605A29F52", 1),
            ]),
        ])
        let device = HomeKitMapping.devices(from: accessory).first
        #expect(device?.capabilityNames == [
            "custom(\(Self.elevation))": "Elevation",
            "custom(\(Self.voltage))": "Voltage",
        ])
        #expect(device?.displayName(of: Capability.custom("E863F10B-079E-48FF-8F27-9C2605A29F52")) ==
            "Characteristic E863F10B")
    }

    @Test("a battery's named custom characteristic folds in with its name")
    func batteryNamesFoldIn() {
        let accessory = HAP.accessory("SENSOR", [
            HAP.service("SVC-MOTION", HAPService.motion, [HAP.char(Char.motionDetected, true)]),
            HAP.service("SVC-BAT", HAPService.battery, [
                HAP.char(Char.batteryLevel, 87),
                HAP.char(Char.statusLowBattery, 0, name: "Status Low Battery"),
                HAP.char(Char.chargingState, 0, name: "Charging State"),
            ]),
        ])
        let device = HomeKitMapping.devices(from: accessory).first
        #expect(device?.capabilities == [.motion, .battery, .lowBattery, .custom(Char.chargingState)])
        #expect(device?.capabilityNames == ["custom(\(Char.chargingState))": "Charging State"])
    }

    @Test("the simulated humidifier names its custom characteristic")
    func simulatedDeviceHasName() async throws {
        let backend = try SimulatedBackend(snapshotData: SimulatedBackendTests.loadFixtureData())
        let humidifier = try #require(try await backend.devices().first { $0.id == SimulatedBackendTests.humidifierID })
        let threshold = Capability.custom("000000CA-0000-1000-8000-0026BB765291")
        #expect(humidifier.displayName(of: threshold) == "Relative Humidity Humidifier Threshold")
        #expect(humidifier.displayName(of: .humidity) == "Humidity")
    }
}
