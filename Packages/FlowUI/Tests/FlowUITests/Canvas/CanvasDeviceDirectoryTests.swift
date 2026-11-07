// CanvasDeviceDirectoryTests — the canvas's device names follow the hub (D-93): the first list, a rename, a
// removal, whether the Home has answered (an empty Home, refused access); live values never change them.

import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@MainActor
@Suite("Canvas device names")
struct CanvasDeviceDirectoryTests {
    @Test("Loaded is an explicit flag, not the list's size: an empty Home that answered is loaded")
    func loadedIsExplicit() {
        #expect(!CanvasDeviceNames.notLoaded.isLoaded)
        #expect(!CanvasDeviceNames(devices: [], isLoaded: false).isLoaded)
        #expect(CanvasDeviceNames(devices: []).isLoaded)
        #expect(CanvasDeviceNames(devices: DeviceTexts.all).isLoaded)
        #expect(CanvasDeviceNames(devices: DeviceTexts.all).entry(DeviceTexts.lightsID)?.label == "Dining Lights")
        #expect(CanvasDeviceNames(devices: [], isLoaded: false) == .notLoaded)
        #expect(CanvasDeviceNames(devices: []) != .notLoaded, "a flip of the flag alone is a change")
    }

    // MARK: - The Home has answered (shared rule with the inspector, HomeAnswer)

    /// A Set step whose stored device is not in the Home, and an import placeholder.
    private static let stored = Action(
        slug: "set", type: .deviceAction, name: "Set",
        config: ["device_id": .string(DeviceTexts.lightsID), "capability": "on_off", "value": false]
    )
    private static let placeholder = Action(
        slug: "open", type: .deviceAction, name: "Open",
        config: ["device_id": "$device.porch_lamp", "capability": "on_off", "value": true]
    )

    @Test("Not answered yet: an empty list keeps the neutral line, never Missing device")
    func notAnsweredIsNeutral() {
        let directory = CanvasDeviceDirectory(coalesce: .seconds(60))
        directory.replace([])
        directory.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .connecting))
        directory.flush()
        #expect(!directory.names.isLoaded)
        let line = CanvasSubtitles.subtitle(for: Self.stored, devices: directory.names)
        #expect(line.text == "On / off → Off")
        #expect(line.warning == nil)
        #expect(CanvasSubtitles.subtitle(for: Self.placeholder, devices: directory.names).text
            == "Choose a device · On / off → On")
        #expect(directory.publishCount == 0, "nothing changed, nothing published")
    }

    @Test("An empty Home that answered, or refused access, reads Missing device", arguments: [
        // `disconnected` as an event: the hub emits it only for a failed connect.
        BackendState.connected, .reconnecting, .notAuthorized, .disconnected,
    ])
    func answeredEmptyHomeIsMissing(state: BackendState) {
        let directory = CanvasDeviceDirectory(coalesce: .seconds(60))
        directory.replace([])
        directory.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: state))
        directory.flush()
        #expect(directory.names.isLoaded, "\(state)")
        let line = CanvasSubtitles.subtitle(for: Self.stored, devices: directory.names)
        #expect(line.text == "Missing device · On / off → Off")
        #expect(line.warning == .missingDevice)
        let open = CanvasSubtitles.subtitle(for: Self.placeholder, devices: directory.names)
        #expect(open.text == "Choose a device · On / off → On")
        #expect(open.warning == .needsDevice)
    }

    @Test("A reading or reachability event schedules no publish")
    func readingPublishesNothing() throws {
        let directory = CanvasDeviceDirectory(coalesce: .seconds(60))
        directory.replace(DeviceTexts.all)
        let count = directory.publishCount
        let id = try #require(DeviceID(rawValue: DeviceTexts.lightsID))
        directory.handle(.stateChanged(device: id, capability: .brightness, value: 10, previous: 40, at: Date()))
        directory.handle(.reachabilityChanged(device: id, reachable: false, at: Date()))
        #expect(!directory.isPublishPending)
        #expect(directory.publishCount == count)
    }

    @Test("The flag flip publishes once, however many state events arrive; a later answer adds nothing")
    func flipPublishesOnce() throws {
        let directory = CanvasDeviceDirectory(coalesce: .seconds(60))
        directory.replace([])
        #expect(directory.publishCount == 0)
        let id = try #require(DeviceID(rawValue: DeviceTexts.lightsID))
        directory.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .connected))
        directory.handle(.stateChanged(device: id, capability: .brightness, value: 10, previous: nil, at: Date()))
        directory.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .reconnecting))
        #expect(directory.isPublishPending, "coalesced, not published yet")
        #expect(!directory.names.isLoaded)
        directory.flush()
        #expect(directory.names.isLoaded)
        #expect(directory.publishCount == 1)
        directory.handle(.backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .notAuthorized))
        #expect(!directory.isPublishPending, "already answered")
        directory.flush()
        #expect(directory.publishCount == 1)
    }

    @Test("Follows a real hub whose Home is empty: once HomeKit connects, a stored device reads Missing device")
    func followsEmptyHub() async throws {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: DeviceKit.homeKitBackendID, devices: []))
        #expect(await !HomeAnswer.hasAnswered(hub), "registered, never connected")
        await hub.connectAll()
        let directory = CanvasDeviceDirectory(coalesce: .milliseconds(1))
        let task = Task { await directory.follow(pollInterval: .milliseconds(5)) { hub } }
        defer { task.cancel() }
        try await UITest.waitUntil("the Home answered") { directory.names.isLoaded }
        #expect(CanvasSubtitles.subtitle(for: Self.stored, devices: directory.names).warning == .missingDevice)
    }

    @Test("Follows a hub whose HomeKit connect failed: the Home answered, so Missing device")
    func followsFailedHub() async throws {
        let hub = DeviceHub()
        await hub.register(RefusingBackend())
        await hub.connectAll()
        #expect(await HomeAnswer.hasAnswered(hub))
        let directory = CanvasDeviceDirectory(coalesce: .milliseconds(1))
        let task = Task { await directory.follow(pollInterval: .milliseconds(5)) { hub } }
        defer { task.cancel() }
        try await UITest.waitUntil("the Home answered") { directory.names.isLoaded }
        #expect(CanvasSubtitles.subtitle(for: Self.stored, devices: directory.names).text
            == "Missing device · On / off → Off")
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

/// A HomeKit backend whose connect fails (access refused at the system level, or HomeKit unavailable).
private actor RefusingBackend: DeviceBackend {
    nonisolated let id = DeviceKit.homeKitBackendID

    func connect() async throws {
        throw DeviceError.backendUnavailable(backend: id, reason: "refused")
    }

    func devices() async throws -> [Device] {
        []
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.unreachable(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.unreachable(device)
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        AsyncStream { $0.finish() }
    }
}
