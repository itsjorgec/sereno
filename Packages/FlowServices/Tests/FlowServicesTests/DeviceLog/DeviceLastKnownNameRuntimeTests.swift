// DeviceLastKnownNameRuntimeTests — `AppRuntime.lastKnownDeviceName(_:)` behind the inspector's "No longer in this
// Home" with the device's last name (D-94), on SimulatedBackend and an in-memory database.

import DeviceKit
import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime last known device name")
struct DeviceLastKnownNameRuntimeTests {
    private typealias Fixture = DeviceLogLastChangeRuntimeTests

    @Test("a stopped runtime knows no names")
    func stopped() async {
        let harness = Fixture.Harness()
        #expect(await harness.runtime.lastKnownDeviceName(Fixture.lampID) == nil)
    }

    @Test("a device the cache saw keeps its name after it left the Home, even with the log off")
    func removedDeviceKeepsItsName() async throws {
        let harness = Fixture.Harness()
        try await harness.start()
        let runtime = harness.runtime
        let log = try #require(await runtime.deviceLog)
        let gone = DeviceID(backend: "sim", accessory: "G1", service: "S1")
        try await log.upsertDevices([DeviceCacheRow(
            id: gone.rawValue,
            backend: "sim",
            name: "Hall Lamp",
            type: "light"
        )])
        _ = try await log.markRemoved(gone.rawValue, at: Fixture.at(1))
        try await runtime.setSetting(SettingsKey.deviceLogEnabled, to: false)
        await runtime.deviceLogSettingsChanged()
        #expect(await runtime.lastKnownDeviceName(gone) == "Hall Lamp")
        #expect(await runtime.lastKnownDeviceName(Fixture.fanID) == nil)
        await runtime.stop()
    }
}
