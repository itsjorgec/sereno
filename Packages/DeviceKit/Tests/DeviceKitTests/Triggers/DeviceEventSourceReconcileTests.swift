import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// `reconcile()` reads the hub's cache, which a change reaches before the source's event loop handles its event.
@Suite("DeviceEventSource: reconcile and events in flight", .timeLimit(.minutes(1)))
struct DeviceEventSourceReconcileTests {
    typealias Fix = TriggerFixture

    @Test("a trigger registered before the hub knew the device fires for a change in flight when reconcile seeds it")
    func reconcileDoesNotSwallowAChangeInFlight() async throws {
        let sensor = makeDevice(
            id: Fix.sensorID, type: .sensor, capabilities: [.temperature], state: ["temperature": 20]
        )
        let sentinel = makeDevice(
            id: Fix.sentinelID, capabilities: [Fix.sentinelCapability],
            state: [Fix.sentinelCapability.stringValue: 0]
        )
        let backend = SimulatedBackend(id: "sim", devices: [sensor, sentinel])
        let hub = DeviceHub()
        await hub.register(backend)
        let recorder = FireRecorder()
        let latch = Latch()
        let flowID = FlowID()
        let sentinelID = ActionID()
        let watchID = ActionID()
        let source = DeviceEventSource(hub: hub, clock: ManualClock(now: Fix.t0)) { fire in
            await recorder.record(fire)
            if fire.actionID == sentinelID {
                await latch.wait()
            }
        }
        // Registered while the hub knows neither device, so nothing is seeded (the launch order of AppRuntime).
        try await source.register(
            flowID: flowID, actionID: sentinelID, slug: "sentinel",
            config: ["device_id": .string(Fix.sentinelID.rawValue), "capability": "custom(sentinel)"]
        )
        try await source.register(
            flowID: flowID, actionID: watchID, slug: "watch",
            config: ["device_id": .string(Fix.sensorID.rawValue), "capability": "temperature", "condition": "changed"]
        )
        await source.start()
        await hub.connectAll()

        // 1. The event loop handles a sentinel change and stays in its handler until the latch opens.
        await backend.simulate(.stateChanged(
            device: Fix.sentinelID, capability: Fix.sentinelCapability, value: 1, previous: 0, at: Fix.t0
        ))
        await recorder.waitUntil("the sentinel fire that holds the loop") { fires in
            fires.contains { $0.actionID == sentinelID }
        }
        // 2. The temperature change reaches the hub's cache; its event waits behind the held loop.
        await backend.simulate(.stateChanged(
            device: Fix.sensorID, capability: .temperature, value: 24, previous: 20, at: Fix.t0
        ))
        await eventually("the change in the hub's cache") {
            await hub.device(Fix.sensorID)?.value(of: .temperature) == 24
        }
        // 3. The connect finishes: reconcile seeds from a cache that is already ahead of the stream.
        await source.reconcile()
        await latch.release()

        await recorder.waitUntil("the temperature change to fire") { fires in
            fires.contains { $0.actionID == watchID }
        }
        // A second sentinel change proves every earlier event was handled, so a duplicate would show.
        await backend.simulate(.stateChanged(
            device: Fix.sentinelID, capability: Fix.sentinelCapability, value: 2, previous: 1, at: Fix.t0
        ))
        await recorder.waitUntil("the second sentinel fire") { fires in
            fires.count { $0.actionID == sentinelID } == 2
        }
        let watched = await recorder.fires.filter { $0.actionID == watchID }
        #expect(watched.count == 1)
        #expect(watched.first?.event["previous_value"] == 20)
        #expect(watched.first?.event["value"] == 24)
    }
}
