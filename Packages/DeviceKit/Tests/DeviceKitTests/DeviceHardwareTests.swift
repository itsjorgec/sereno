import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// `Device.hardware` (manufacturer, model, firmware): normalised, carried from the HomeKit snapshot, never coded,
/// and a change of it is a structural update, never a state change.
@Suite("Device hardware facts", .timeLimit(.minutes(1)))
struct DeviceHardwareTests {
    typealias Fix = TriggerFixture

    static let full = Device.Hardware(manufacturer: "Aqara", model: "Motion Sensor P1", firmware: "1.0.0_0025")

    // MARK: - Value

    @Test func emptyAndWhitespacePartsBecomeNil() {
        let hardware = Device.Hardware(manufacturer: "  Aqara\n", model: "   ", firmware: "")
        #expect(hardware.manufacturer == "Aqara")
        #expect(hardware.model == nil)
        #expect(hardware.firmware == nil)
        #expect(!hardware.isEmpty)
        #expect(Device.Hardware.make(manufacturer: " ", model: nil, firmware: "\t") == nil)
    }

    @Test func aDeviceKeepsNoEmptyHardware() {
        let device = Device(
            id: Fix.lampID, backend: "sim", name: "Lamp", room: nil, type: .light, capabilities: [.onOff],
            reachable: true, lastSeen: nil, state: [:], hardware: Device.Hardware(manufacturer: " ")
        )
        #expect(device.hardware == nil)
    }

    @Test func codingNeverWritesOrReadsHardware() throws {
        var device = makeDevice(id: Fix.lampID, name: "Lamp", capabilities: [.onOff], state: ["on_off": true])
        device.hardware = Self.full
        let data = try JSONEncoder().encode(device)
        let text = try #require(String(data: data, encoding: .utf8))
        for word in ["hardware", "manufacturer", "model", "firmware", "Aqara", "Motion Sensor P1", "1.0.0_0025"] {
            #expect(!text.contains(word), "encoded device contains \(word)")
        }
        let decoded = try JSONDecoder().decode(Device.self, from: data)
        #expect(decoded.hardware == nil)
        var withoutHardware = device
        withoutHardware.hardware = nil
        #expect(decoded == withoutHardware)
    }

    // MARK: - HomeKit mapping and session

    static func sensor(firmware: String?) -> HAPAccessorySnapshot {
        HAPAccessorySnapshot(
            uuid: "SENSOR", name: "Hall Sensor", room: "Hall",
            services: [
                HAP.information,
                HAP.service("SVC-MOTION", HAPService.motion, [HAP.char(HAPCharacteristic.motionDetected, false)]),
                HAP.service("SVC-BATTERY", HAPService.battery, [HAP.char(HAPCharacteristic.batteryLevel, 80)]),
            ],
            hardware: Device.Hardware.make(manufacturer: "Aqara", model: "Motion Sensor P1", firmware: firmware)
        )
    }

    @Test func mappingCarriesTheAccessorysHardwareToItsDevices() throws {
        let devices = HomeKitMapping.devices(from: Self.sensor(firmware: "1.0.0_0025"))
        let device = try #require(devices.first)
        #expect(devices.count == 1)
        #expect(device.hardware == Self.full)
        #expect(HomeKitMapping.devices(from: HAP.lamp()).allSatisfy { $0.hardware == nil })
    }

    @Test func aFirmwareUpdateIsAStructuralUpdateNotAStateChange() throws {
        var session = HomeKitSession()
        _ = session.handle(.authorizationChanged(.authorized))
        _ = session.handle(.homesUpdated(
            [Self.sensor(firmware: "1.0.0_0025")],
            homes: [HomeInfo(id: HomeID("H"), name: "Home")],
            at: Date()
        ))
        let updated = Self.sensor(firmware: "1.0.0_0030")
        let at = Date(timeIntervalSince1970: 2000)
        let effects = session.handle(.homesUpdated([updated], homes: [HomeInfo(id: HomeID("H"), name: "Home")], at: at))
        let device = try #require(HomeKitMapping.devices(from: updated).first)
        #expect(device.hardware?.firmware == "1.0.0_0030")
        #expect(effects == [.emit([.deviceAdded(device)]), .subscribeAll, .reconcile([device.id])])
        #expect(session.devices[device.id]?.hardware?.firmware == "1.0.0_0030")

        // The same snapshot again changes nothing.
        let again = session.handle(.homesUpdated([updated], homes: [HomeInfo(id: HomeID("H"), name: "Home")], at: at))
        #expect(again == [.subscribeAll, .reconcile([device.id])])
    }

    // MARK: - Hub and triggers

    @Test func aHardwareChangeUpdatesTheHubAndFiresNoTrigger() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(["device_id": .string(Fix.lampID.rawValue), "capability": "on_off"])
        let before = try #require(await harness.hub.device(Fix.lampID))
        var updated = before
        updated.hardware = Device.Hardware(manufacturer: "Nanoleaf", model: "Essentials A19", firmware: "3.6.0")
        await harness.backend.simulate(.deviceAdded(updated))
        #expect(await harness.settle().isEmpty)
        #expect(await harness.hub.device(Fix.lampID)?.hardware?.firmware == "3.6.0")
        #expect(await harness.hub.device(Fix.lampID)?.state == before.state)

        // A real change after it still fires once, with the right previous value and the fixed device shape.
        await harness.change(Fix.lampID, .onOff, false)
        let fires = await harness.settle()
        let fire = try #require(fires.first)
        #expect(fires.count == 1)
        #expect(fire.event["previous_value"] == true)
        let summary = try #require(fire.event["device"]?.objectValue)
        #expect(Set(summary.keys) == ["id", "name", "home", "room", "type"])
    }

    // MARK: - SimulatedBackend

    @Test func theFixtureHasHardwareOnSomeDevicesOnly() async throws {
        let url = try #require(
            Bundle.module.url(forResource: "devices", withExtension: "json", subdirectory: "Resources")
        )
        let backend = try SimulatedBackend(snapshotData: Data(contentsOf: url))
        let devices = try await backend.devices()
        let byName = Dictionary(devices.map { ($0.name, $0) }) { first, _ in first }
        #expect(byName["Living Room Motion"]?.hardware == Self.full)
        #expect(byName["Front Door"]?.hardware?.firmware == nil)
        #expect(byName["Front Door"]?.hardware?.model == "Assure Lock 2")
        #expect(byName["TV Plug"]?.hardware == nil)
        #expect(devices.contains { $0.hardware == nil })
        #expect(devices.contains { $0.hardware != nil })
    }
}
