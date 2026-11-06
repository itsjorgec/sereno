// DeviceEventRecorderTests — what lands in `device_state_log` and `devices_cache`, when it is flushed, and what a
// failed write or a disabled log does (ADR 0030 §1–4).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device event recorder")
struct DeviceEventRecorderTests {
    typealias Fix = DeviceLogFixture

    @Test("state and reachability rows carry kind, capability, value and previous; stop() flushes")
    func stateAndReachability() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        await harness.setTemperature(21.5, from: 20)
        await harness.backend.setReachable(Fix.lampID, false)
        try await harness.waitForStats("two buffered rows") { $0.buffered == 2 }
        #expect(try await harness.entries().isEmpty, "nothing is written before a flush")

        await harness.recorder.stop()

        let entries = try await harness.entries()
        #expect(entries.count == 2)
        let state = try #require(entries.first { $0.kind == .state })
        #expect(state.deviceID == Fix.thermoID.rawValue)
        #expect(state.capability == "temperature")
        #expect(state.value == .number(21.5))
        #expect(state.previous == .number(20))
        #expect(state.observedAt == Fix.t0)
        let reachability = try #require(entries.first { $0.kind == .reachability })
        #expect(reachability.deviceID == Fix.lampID.rawValue)
        #expect(reachability.capability == "reachable")
        #expect(reachability.value == .bool(false))
        #expect(reachability.previous == nil)
        #expect(await harness.recorder.stats() == DeviceEventRecorderStats(buffered: 0, written: 2, dropped: 0))
    }

    @Test("a join is an added row and a cache row; a re-announced device is not a join; removal keeps the name")
    func addedAndRemoved() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        await harness.backend.simulate(.deviceAdded(Fix.plug))
        await harness.backend.simulate(.deviceAdded(Fix.lamp))
        await harness.backend.simulate(.deviceRemoved(Fix.lampID))
        try await harness.waitForStats("two buffered rows") { $0.buffered == 2 }
        await harness.recorder.stop()

        let entries = try await harness.entries()
        #expect(entries.map(\.kind) == [.added, .removed])
        #expect(entries[0].deviceID == Fix.plugID.rawValue)
        #expect(entries[0].capability == "device")
        #expect(entries[0].value == .string("Kettle Plug"))
        #expect(entries[1].deviceID == Fix.lampID.rawValue)
        #expect(entries[1].value == .string("Den Lamp"))
        #expect(entries.allSatisfy { $0.observedAt == Fix.t0 })

        let cache = try await harness.repository.devices(includingRemoved: true)
        #expect(Set(cache.map(\.id)) == [Fix.lampID.rawValue, Fix.thermoID.rawValue, Fix.plugID.rawValue])
        let lamp = try #require(cache.first { $0.id == Fix.lampID.rawValue })
        #expect(lamp.removedAt == Fix.t0)
        #expect(lamp.name == "Den Lamp")
        let plug = try #require(cache.first { $0.id == Fix.plugID.rawValue })
        #expect(plug.removedAt == nil)
        #expect(plug.capabilities == .array(["on_off"]))
    }

    @Test("a removed device the cache never saw is named by its id")
    func removedUnknownDevice() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        let ghost = DeviceID(backend: "sim", accessory: "G", service: "G")
        await harness.backend.simulate(.deviceRemoved(ghost))
        try await harness.waitForStats("one buffered row") { $0.buffered == 1 }
        await harness.recorder.stop()
        let entry = try #require(try await harness.entries().first)
        #expect(entry.kind == .removed)
        #expect(entry.value == .string(ghost.rawValue))
    }

    @Test("capabilities in device_log.excluded_capabilities are not recorded")
    func excludedCapabilities() async throws {
        let harness = try await RecorderHarness.make(
            settings: [SettingsKey.deviceLogExcludedCapabilities: ["temperature", "reachable"]]
        )
        await harness.recorder.start()
        await harness.setTemperature(22, from: 20)
        await harness.backend.setReachable(Fix.lampID, false)
        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .brightness, value: 80, previous: 40, at: Fix.t0
        ))
        try await harness.waitForStats("the brightness row") { $0.buffered == 1 }
        await harness.recorder.stop()
        let entries = try await harness.entries()
        #expect(entries.map(\.capability) == ["brightness"])
    }

    @Test("the post-connect refresh writes what is buffered; a capability left out after it drops only unwritten rows")
    func refreshFlushThenExclusion() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        #expect(await harness.recorder.stats().devicesRefreshed == 0)
        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .brightness, value: 80, previous: 40, at: Fix.t0
        ))
        try await harness.waitForStats("the first brightness row") { $0.buffered == 1 }

        await harness.recorder.refreshDevices()
        #expect(await harness.recorder.stats() == DeviceEventRecorderStats(written: 1, devicesRefreshed: 1))

        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .brightness, value: 90, previous: 80, at: Fix.t0
        ))
        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .onOff, value: true, previous: false, at: Fix.t0
        ))
        try await harness.waitForStats("the second brightness row and the on_off row") { $0.buffered == 2 }
        try await harness.database.setSetting(SettingsKey.deviceLogExcludedCapabilities, to: ["brightness"])
        await harness.recorder.reloadSettings()
        #expect(await harness.recorder.stats().buffered == 1)

        await harness.recorder.stop()
        let entries = try await harness.entries()
        #expect(entries.map(\.capability) == ["brightness", "on_off"], "the row written before the exclusion stays")
        #expect(entries.first?.value == .number(80))
    }

    @Test("a full batch of 200 rows is written at once, without waiting for the tick")
    func flushOnBatchSize() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        for step in 0 ..< 200 {
            await harness.setTemperature(Double(step), from: Double(step) - 1)
        }
        try await harness.waitForStats("200 written") { $0.written == 200 }
        #expect(await harness.clock.now == Fix.t0, "the clock never moved")
        #expect(try await harness.entries().count == 200)
        await harness.recorder.stop()
    }

    @Test("buffered rows are written on the 1 s tick")
    func flushOnTick() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        await harness.setTemperature(21, from: 20)
        try await harness.waitForStats("one buffered row") { $0.buffered == 1 }
        await waitForSleeper(on: harness.clock, deadline: Fix.t0.addingTimeInterval(1))
        await harness.clock.advance(by: 1)
        try await harness.waitForStats("one written") { $0.written == 1 }
        #expect(try await harness.entries().count == 1)
        await harness.recorder.stop()
    }

    @Test("a failed write drops the batch and counts it; the next batch still lands")
    func failedWriteIsDropped() async throws {
        let harness = try await RecorderHarness.make(failures: 1)
        await harness.recorder.start()
        for step in 0 ..< 3 {
            await harness.setTemperature(Double(step), from: Double(step) - 1)
        }
        try await harness.waitForStats("three buffered") { $0.buffered == 3 }
        await waitForSleeper(on: harness.clock, deadline: Fix.t0.addingTimeInterval(1))
        await harness.clock.advance(by: 1)
        try await harness.waitForStats("three dropped") { $0.dropped == 3 }

        await harness.setTemperature(30, from: 2)
        await harness.setTemperature(31, from: 30)
        try await harness.waitForStats("two buffered") { $0.buffered == 2 }
        await waitForSleeper(on: harness.clock, deadline: Fix.t0.addingTimeInterval(2))
        await harness.clock.advance(by: 1)
        try await harness.waitForStats("two written") { $0.written == 2 }

        #expect(await harness.recorder.stats() == DeviceEventRecorderStats(buffered: 0, written: 2, dropped: 3))
        #expect(try await harness.entries().map(\.value) == [.number(30), .number(31)])
        await harness.recorder.stop()
    }

    @Test("with device_log.enabled false the cache is kept and no row is recorded")
    func disabledKeepsCacheOnly() async throws {
        let harness = try await RecorderHarness.make(settings: [SettingsKey.deviceLogEnabled: false])
        await harness.recorder.start()
        #expect(try await harness.repository.devices().count == 2, "start() wrote the cache")
        await harness.setTemperature(21, from: 20)
        await harness.backend.simulate(.deviceAdded(Fix.plug))
        try await waitFor("the plug cached on a tick") {
            await harness.clock.advance(by: 1)
            return try await harness.repository.devices().count == 3
        }
        await harness.recorder.stop()
        #expect(try await harness.entries().isEmpty)
        #expect(await harness.recorder.stats() == DeviceEventRecorderStats())
    }

    @Test("start() caches the hub's devices with capability slugs, reachability and last seen")
    func cacheOnStart() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        let cache = try await harness.repository.devices()
        let lamp = try #require(cache.first { $0.id == Fix.lampID.rawValue })
        #expect(lamp == DeviceCacheRow(
            id: Fix.lampID.rawValue, backend: "sim", name: "Den Lamp", room: "Den", type: "light",
            capabilities: .array(["on_off", "brightness"]), lastSeen: Fix.t0, reachable: true
        ))
        #expect(cache.count == 2)
        await harness.recorder.stop()
    }

    @Test("the cache keeps HomeKit's characteristic names, so removed devices still read by name (D-71)")
    func cacheKeepsCapabilityNames() async throws {
        let slug = "custom(0000000D-0000-1000-8000-0026BB765291)"
        var weather = Fix.thermo
        weather.capabilities.append(.custom("0000000D-0000-1000-8000-0026BB765291"))
        weather.capabilityNames = [slug: "Elevation"]
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "sim", devices: [Fix.lamp, weather]))
        await hub.connectAll()
        let repository = try DeviceLogRepository(database: AppDatabase.inMemory())
        let recorder = DeviceEventRecorder(hub: hub, repository: repository, clock: ManualClock(now: Fix.t0))
        await recorder.start()
        let cached = try #require(try await repository.devices().first { $0.id == Fix.thermoID.rawValue })
        #expect(cached.capabilityNames == [slug: "Elevation"])
        #expect(try await repository.capabilityNames() == [slug: "Elevation"])
        await recorder.stop()
    }

    @Test("the cache is refreshed when a backend reports connected after start")
    func cacheRefreshOnConnected() async throws {
        let clock = ManualClock(now: Fix.t0)
        let backend = QuietBackend(devices: [Fix.lamp, Fix.thermo, Fix.plug])
        let hub = DeviceHub()
        await hub.register(backend)
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        let recorder = DeviceEventRecorder(hub: hub, repository: repository, clock: clock)
        await recorder.start()
        #expect(try await repository.devices().isEmpty, "the hub knew no device at start")

        await hub.connectAll()
        #expect(try await repository.devices().isEmpty, "a silent connect writes nothing by itself")
        await backend.announceConnected()
        try await waitFor("three cached devices") { try await repository.devices().count == 3 }

        await recorder.refreshDevices()
        #expect(try await repository.devices().count == 3, "refreshDevices() is an idempotent upsert")
        await recorder.stop()
    }
}
