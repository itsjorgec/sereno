import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// D-113: `Device.readOnlyCapabilities` holds the writable capabilities a device's own implementation cannot write.
@Suite("Device read-only capabilities (D-113)")
struct DeviceReadOnlyTests {
    typealias Char = HAPCharacteristic

    /// A fan whose Rotation Speed HomeKit marks read-only and whose On is writable.
    static let fan = HAP.accessory("FAN", name: "Ceiling Fan", [
        HAP.service("SVC", HAPService.fan, [
            HAP.char(Char.on, true, writable: true),
            HAP.char(Char.rotationSpeed, 50, writable: false),
            HAP.char(Char.rotationDirection, 0, writable: true),
        ]),
    ])

    @Test func nonWritableImplementationIsReadOnlyAndWritableIsNot() throws {
        let device = try #require(HomeKitMapping.devices(from: Self.fan).first)
        #expect(device.capabilities == [.onOff, .fanSpeed, .fanDirection])
        #expect(device.readOnlyCapabilities == [.fanSpeed])
        #expect(!device.canWrite(.fanSpeed))
        #expect(device.canWrite(.onOff))
        #expect(device.canWrite(.fanDirection))
        #expect(!device.canWrite(.brightness))
    }

    @Test func readOnlyReadingsAreNotListed() throws {
        let sensor = HAP.accessory([
            HAP.service("SVC", HAPService.temperature, [HAP.char(Char.currentTemperature, 20, writable: false)]),
        ])
        let device = try #require(HomeKitMapping.devices(from: sensor).first)
        #expect(device.readOnlyCapabilities.isEmpty)
        #expect(!device.canWrite(.temperature))
    }

    @Test func codedOnlyWhenNonEmpty() throws {
        let device = try #require(HomeKitMapping.devices(from: Self.fan).first)
        let data = try JSONEncoder().encode(device)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["read_only_capabilities"] as? [String] == ["fan_speed"])
        #expect(try JSONDecoder().decode(Device.self, from: data).readOnlyCapabilities == [.fanSpeed])

        var writable = device
        writable.readOnlyCapabilities = []
        let plain = try #require(String(bytes: JSONEncoder().encode(writable), encoding: .utf8))
        #expect(!plain.contains("read_only_capabilities"))
        #expect(try JSONDecoder().decode(Device.self, from: Data(plain.utf8)).readOnlyCapabilities.isEmpty)
    }

    /// The simulator refuses a write the fixture marks read-only, and a word the device type cannot take.
    @Test func simulatorHonoursReadOnlyAndSubsets() async throws {
        let fan = DeviceID(backend: "simulated", accessory: "FAN", service: "SVC")
        let heater = DeviceID(backend: "simulated", accessory: "HC", service: "SVC")
        let fixture = Data("""
        {"devices": [
          {"id": "\(fan.rawValue)", "backend": "simulated", "name": "Fan", "type": "fan",
           "capabilities": ["on_off", "fan_speed"], "reachable": true, "state": {"on_off": true, "fan_speed": 50},
           "read_only_capabilities": ["fan_speed"]},
          {"id": "\(heater.rawValue)", "backend": "simulated", "name": "Heat Pump", "type": "heater_cooler",
           "capabilities": ["on_off", "thermostat_mode"], "reachable": true,
           "state": {"on_off": true, "thermostat_mode": "heat"}}
        ]}
        """.utf8)
        let backend = try SimulatedBackend(snapshotData: fixture)
        await #expect(throws: DeviceError.notWritable(.fanSpeed)) {
            try await backend.write(fan, .fanSpeed, 30)
        }
        try await backend.write(fan, .onOff, false)
        #expect(try await backend.read(fan, .onOff) == false)
        await #expect(throws: DeviceError.invalidValue(.thermostatMode, "off")) {
            try await backend.write(heater, .thermostatMode, "off")
        }
        try await backend.write(heater, .thermostatMode, "cool")
        #expect(try await backend.read(heater, .thermostatMode) == "cool")
    }
}
