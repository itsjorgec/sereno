// DeviceLogHardwareTests — a firmware update re-announces a device as `deviceAdded` (`Device.hardware` is part of
// `Hashable`). For a device already present that is not a join and not a change: no device-log row, and the hardware
// strings never reach `devices_cache` (`hardware` is not `Codable`, shown only on the device page).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device log and hardware-only updates")
struct DeviceLogHardwareTests {
    typealias Fix = DeviceLogFixture

    @Test("a deviceAdded that differs only in hardware writes no row and caches no hardware")
    func hardwareOnlyUpdate() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        var updated = Fix.lamp
        updated.hardware = Device.Hardware.make(
            manufacturer: "Acme Lighting", model: "AL-9000", firmware: "7.3.1-beta"
        )
        #expect(updated != Fix.lamp, "the hardware makes the device differ")
        await harness.backend.simulate(.deviceAdded(updated))
        // A fence: the hub and the recorder handle events in order, so once this row is buffered the update was seen.
        await harness.setTemperature(21.5, from: 20)
        try await harness.waitForStats("the fence row buffered") { $0.buffered == 1 }
        await harness.recorder.stop()
        let hubLamp = await harness.hub.devices().first { $0.id == Fix.lampID }
        #expect(hubLamp?.hardware == updated.hardware, "the update went through the hub")

        let entries = try await harness.entries()
        #expect(entries.count == 1, "only the fence row: \(entries.map(\.kind))")
        #expect(entries.allSatisfy { $0.deviceID == Fix.thermoID.rawValue })

        let cache = try await harness.repository.devices(includingRemoved: true)
        let lamp = try #require(cache.first { $0.id == Fix.lampID.rawValue })
        #expect(lamp.removedAt == nil)
        #expect(lamp.name == "Den Lamp")
        let cached = String(describing: cache)
        for text in ["Acme Lighting", "AL-9000", "7.3.1-beta"] {
            #expect(!cached.contains(text), "\(text) reached the device cache")
        }
    }
}
