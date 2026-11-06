// CanvasDeviceDirectoryTests — the canvas's device names follow the hub (D-93): the first list, a rename, a
// removal; live values never change them.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@MainActor
@Suite("Canvas device names")
struct CanvasDeviceDirectoryTests {
    @Test("An empty list counts as not loaded, so nothing reads Missing device before HomeKit connects")
    func emptyIsNotLoaded() {
        #expect(!CanvasDeviceNames(devices: []).isLoaded)
        #expect(CanvasDeviceNames(devices: DeviceTexts.all).isLoaded)
        #expect(CanvasDeviceNames(devices: DeviceTexts.all).entry(DeviceTexts.lightsID)?.label == "Dining Lights")
    }

    @Test("Live values and reachability leave the names alone; a rename and a removal change them")
    func followsNamesOnly() async throws {
        let directory = CanvasDeviceDirectory(coalesce: .milliseconds(1))
        directory.replace(DeviceTexts.all)
        let loaded = directory.names
        let id = try #require(DeviceID(rawValue: DeviceTexts.lightsID))
        directory.handle(.stateChanged(device: id, capability: .brightness, value: 10, previous: 40, at: Date()))
        directory.handle(.reachabilityChanged(device: id, reachable: false, at: Date()))
        try await Task.sleep(for: .milliseconds(20))
        #expect(directory.names == loaded)

        var renamed = DeviceTexts.all[0]
        renamed.name = "Table Lights"
        directory.handle(.deviceAdded(renamed))
        try await UITest
            .waitUntil("the rename") { directory.names.entry(DeviceTexts.lightsID)?.label == "Table Lights" }

        directory.handle(.deviceRemoved(id))
        try await UITest.waitUntil("the removal") { directory.names.entry(DeviceTexts.lightsID) == nil }
    }

    @Test("Follows a real hub on the simulated backend: first list, then a rename")
    func followsHub() async throws {
        let backend = SimulatedBackend(id: "homekit", devices: DeviceTexts.all)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let directory = CanvasDeviceDirectory(coalesce: .milliseconds(1))
        let task = Task { await directory.follow(pollInterval: .milliseconds(5)) { hub } }
        defer { task.cancel() }
        try await UITest.waitUntil("the first list") { directory.names.isLoaded }
        #expect(directory.names.entry(DeviceTexts.lockID)?.label == "Back Door (Lock)")

        var renamed = DeviceTexts.all[0]
        renamed.name = "Table Lights"
        await backend.simulate(.deviceAdded(renamed))
        try await UITest
            .waitUntil("the rename") { directory.names.entry(DeviceTexts.lightsID)?.label == "Table Lights" }
    }
}
