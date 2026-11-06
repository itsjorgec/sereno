// DeviceLogFollowUpTests — reachability in devices_cache, offline removals at the post-connect refresh only, and
// "Prune now" over the device log (ADR 0030 §3–4).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device log follow-ups")
struct DeviceLogFollowUpTests {
    typealias Fix = DeviceLogFixture

    static let stale = Device(
        id: DeviceID(backend: "sim", accessory: "A9", service: "S9"), backend: "sim", name: "Old Heater",
        room: "Attic", type: .outlet, capabilities: [.onOff], reachable: true, lastSeen: nil, state: [:]
    )

    static let staleRow = DeviceCacheRow(
        id: stale.id.rawValue, backend: "sim", name: "Old Heater", room: "Attic", type: "outlet",
        capabilities: ["on_off"], reachable: true
    )

    @Test("a reachability change updates reachable and last_seen in devices_cache on the next flush")
    func reachabilityUpdatesCache() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        let at = Fix.t0.addingTimeInterval(5)
        await harness.backend.simulate(.reachabilityChanged(device: Fix.lampID, reachable: false, at: at))
        try await harness.waitForStats("the reachability row") { $0.buffered == 1 }
        await waitForSleeper(on: harness.clock, deadline: Fix.t0.addingTimeInterval(1))
        await harness.clock.advance(by: 1)
        try await harness.waitForStats("written") { $0.written == 1 }

        let lamp = try #require(try await harness.repository.devices().first { $0.id == Fix.lampID.rawValue })
        #expect(lamp.reachable == false)
        #expect(lamp.lastSeen == at)
        #expect(lamp.removedAt == nil)
        await harness.recorder.stop()
    }

    @Test("reachability reaches the cache even with the log disabled")
    func reachabilityWhenDisabled() async throws {
        let harness = try await RecorderHarness.make(settings: [SettingsKey.deviceLogEnabled: false])
        await harness.recorder.start()
        await harness.backend.simulate(.reachabilityChanged(device: Fix.thermoID, reachable: false, at: Fix.t0))
        try await waitFor("the thermometer unreachable in the cache") {
            await harness.clock.advance(by: 1)
            return try await harness.repository.devices().first { $0.id == Fix.thermoID.rawValue }?.reachable == false
        }
        await harness.recorder.stop()
        #expect(try await harness.entries().isEmpty)
    }

    @Test("only the post-connect refresh marks a device the hub no longer lists; re-adding clears the mark")
    func offlineRemoval() async throws {
        let harness = try await RecorderHarness.make()
        let other = DeviceCacheRow(id: "other:a:b", backend: "other", name: "Other Backend Lamp", type: "light")
        try await harness.repository.upsertDevices([Self.staleRow, other])

        await harness.recorder.start()
        #expect(
            try await harness.repository.devices().contains { $0.id == Self.stale.id.rawValue },
            "the start-time refresh does not mark"
        )

        await harness.backend.simulate(.backendStateChanged(backend: "sim", state: .connected))
        await harness.setTemperature(21, from: 20)
        try await harness.waitForStats("the event after connected") { $0.buffered == 1 }
        #expect(
            try await harness.repository.devices().contains { $0.id == Self.stale.id.rawValue },
            "the connected-event refresh does not mark"
        )

        await harness.recorder.refreshDevices()
        let present = try await harness.repository.devices().map(\.id)
        #expect(
            Set(present) == [Fix.lampID.rawValue, Fix.thermoID.rawValue, "other:a:b"],
            "the stale device is marked; a backend that is not connected is left alone"
        )
        let heater = try #require(
            try await harness.repository.devices(includingRemoved: true).first { $0.id == Self.stale.id.rawValue }
        )
        #expect(heater.removedAt == Fix.t0)
        #expect(heater.name == "Old Heater")

        await harness.backend.simulate(.deviceAdded(Self.stale))
        try await harness.waitForStats("the added row (the refresh flushed the state row)") { $0.buffered == 1 }
        await harness.recorder.stop()
        #expect(try await harness.repository.devices().contains { $0.id == Self.stale.id.rawValue })
        let kinds = try await harness.entries().map(\.kind)
        #expect(kinds == [.state, .added], "the offline mark writes no row; the return is a join")
    }

    @Test("the post-connect refresh marks nothing when the hub lists no device")
    func emptyHubMarksNothing() async throws {
        let clock = ManualClock(now: Fix.t0)
        let backend = SimulatedBackend(id: "sim", devices: [])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        try await repository.upsertDevices([Self.staleRow])
        let recorder = DeviceEventRecorder(hub: hub, repository: repository, clock: clock)
        await recorder.start()
        await recorder.refreshDevices()
        #expect(try await repository.devices().count == 1)
        await recorder.stop()
    }

    @Test("Prune now prunes the device log with the run history")
    func pruneNowPrunesDeviceLog() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let deviceLog = try #require(await harness.runtime.deviceLog)
        try await deviceLog.append([
            DeviceLogEntry(deviceID: "d", capability: "c", value: 1, observedAt: RuntimeHarness.t0),
        ])
        #expect(try await harness.runtime.pruneAll().deviceLog.rowsDeleted == 0)
        await harness.clock.advance(by: 31 * 86400)
        let result = try await harness.runtime.pruneAll()
        #expect(result.deviceLog.rowsDeleted == 1)
        #expect(result.deviceLog.remainingBytes == 0)
        #expect(result.runs == PruneResult(runsDeleted: 0, executionsDeleted: 0, remainingPayloadBytes: 0))

        try await deviceLog.append([
            DeviceLogEntry(deviceID: "d", capability: "c", value: 2, observedAt: RuntimeHarness.t0),
        ])
        _ = try await harness.runtime.pruneNow()
        #expect(try await deviceLog.stats().rows == 0, "pruneNow keeps its shape and prunes the log too")
        await harness.runtime.stop()
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.pruneAll() }
    }
}
