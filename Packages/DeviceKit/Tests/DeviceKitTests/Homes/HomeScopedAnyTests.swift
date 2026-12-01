// HomeScopedAnyTests — `"any"` means any device in the Flow's home (ADR 0041 §4): the Device Event trigger and the
// Device Action `get` list form. A Flow without a home keeps today's meaning, every device.

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

@Suite("\"any\" is per home (ADR 0041 §4)", .timeLimit(.minutes(1)))
struct HomeScopedAnyTests {
    typealias Fix = TriggerFixture

    static let devices = SimulatedBackend.twoHomeDevices(backend: "sim")
    static func id(_ name: String, _ home: HomeInfo) -> DeviceID {
        devices.first { $0.name == name && $0.home?.id == home.id }?.id
            ?? DeviceID(backend: "sim", accessory: "missing", service: "0")
    }

    static let homeA = SimulatedBackend.homeA
    static let beach = SimulatedBackend.beachHouse
    static let anyMotion: [String: JSONValue] = [
        "device_id": "any",
        "capability": "motion",
        "condition": "equals",
        "value": true,
    ]

    @Test("an any trigger of Home A fires for Home A's sensor only; one without a home fires for both")
    func triggerIsolation() async throws {
        let harness = try await TriggerHarness.make(extra: Self.devices)
        let scoped = ActionID()
        try await harness.source.register(
            flowID: harness.flowID, actionID: scoped, slug: "home_a", config: Self.anyMotion, homeID: Self.homeA.id
        )
        let global = try await harness.register(Self.anyMotion, slug: "everywhere")
        await harness.change(Self.id("Deck Motion", Self.beach), .motion, true)
        await harness.change(Self.id("Hallway Motion", Self.homeA), .motion, true)
        let fires = await harness.settle()
        let homeAFires = fires.filter { $0.actionID == scoped }
        #expect(homeAFires.count == 1)
        #expect(homeAFires.first?.event["device"]?["name"] == "Hallway Motion")
        #expect(homeAFires.first?.event["device"]?["home"] == "Home A")
        #expect(fires.count { $0.actionID == global } == 2)
    }

    @Test("same-named devices in two homes: a Beach House any trigger sees only Beach House's lamp")
    func sameNameIsolation() async throws {
        let harness = try await TriggerHarness.make(extra: Self.devices)
        let scoped = ActionID()
        try await harness.source.register(
            flowID: harness.flowID, actionID: scoped, slug: "beach_lamp",
            config: ["device_id": "any", "capability": "brightness"], homeID: Self.beach.id
        )
        await harness.change(Self.id("Living Room Lamp", Self.homeA), .brightness, 90)
        await harness.change(Self.id("Living Room Lamp", Self.beach), .brightness, 70)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["device"]?["id"]?.stringValue == Self.id("Living Room Lamp", Self.beach).rawValue)
        #expect(fires.first?.event["device"]?["home"] == "Beach House")
    }

    @Test("a named device of another home keeps working (the home only scopes any)")
    func namedDeviceOtherHome() async throws {
        let harness = try await TriggerHarness.make(extra: Self.devices)
        let deck = Self.id("Deck Motion", Self.beach)
        let named = ActionID()
        try await harness.source.register(
            flowID: harness.flowID, actionID: named, slug: "deck",
            config: ["device_id": .string(deck.rawValue), "capability": "motion"], homeID: Self.homeA.id
        )
        await harness.change(deck, .motion, true)
        #expect(await harness.settle().count { $0.actionID == named } == 1)
    }

    @Test("a device added later in the trigger's home is watched; one in the other home is not")
    func addedLater() async throws {
        let harness = try await TriggerHarness.make(extra: Self.devices)
        let scoped = ActionID()
        try await harness.source.register(
            flowID: harness.flowID, actionID: scoped, slug: "home_a", config: Self.anyMotion, homeID: Self.homeA.id
        )
        func sensor(_ accessory: String, _ home: HomeInfo) -> Device {
            var device = makeDevice(
                id: DeviceID(backend: "sim", accessory: accessory, service: "1"), name: "New Motion", type: .sensor,
                capabilities: [.motion], state: ["motion": false]
            )
            device.home = home.ref
            return device
        }
        let inA = sensor("new-a", Self.homeA)
        let inBeach = sensor("new-b", Self.beach)
        await harness.backend.simulate(.deviceAdded(inA))
        await harness.backend.simulate(.deviceAdded(inBeach))
        await harness.change(inBeach.id, .motion, true)
        await harness.change(inA.id, .motion, true)
        let fires = await harness.settle().filter { $0.actionID == scoped }
        #expect(fires.map { $0.event["device"]?["id"]?.stringValue } == [inA.id.rawValue])
    }

    @Test("a change that arrives before the source learned the device's home is matched by the hub's home")
    func homeLearnedFromHub() async throws {
        // A backend's devices reach the hub's cache at connect without a `deviceAdded`: a source started (and its
        // any trigger registered) before the connect has no snapshot of them until the next reconcile.
        let sentinel = makeDevice(
            id: Fix.sentinelID, name: "Sentinel", capabilities: [Fix.sentinelCapability],
            state: [Fix.sentinelCapability.stringValue: 0]
        )
        let backend = SimulatedBackend(
            id: "sim", devices: Self.devices + [sentinel], homes: SimulatedBackend.sampleHomes
        )
        let clock = ManualClock(now: Fix.t0)
        let hub = DeviceHub(clock: clock)
        await hub.register(backend)
        let recorder = FireRecorder()
        let source = DeviceEventSource(hub: hub, clock: clock) { await recorder.record($0) }
        let harness = TriggerHarness(backend: backend, hub: hub, clock: clock, recorder: recorder, source: source)
        try await source.register(
            flowID: harness.flowID, actionID: harness.sentinelActionID, slug: "sentinel",
            config: ["device_id": .string(Fix.sentinelID.rawValue), "capability": "custom(sentinel)"]
        )
        let scoped = ActionID()
        try await source.register(
            flowID: harness.flowID, actionID: scoped, slug: "beach", config: Self.anyMotion, homeID: Self.beach.id
        )
        await source.start()
        await hub.connectAll()
        await harness.change(Self.id("Hallway Motion", Self.homeA), .motion, true)
        await harness.change(Self.id("Deck Motion", Self.beach), .motion, true)
        let fires = await harness.settle().filter { $0.actionID == scoped }
        #expect(fires.map { $0.event["device"]?["name"] } == ["Deck Motion"])
    }

    @Test("get with any reads the Flow's home (flow.home_id), or every home without one")
    func getPerHome() async throws {
        let backend = SimulatedBackend(id: "sim", devices: Self.devices, homes: SimulatedBackend.sampleHomes)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let executor = DeviceActionExecutor(hub: hub, clock: ManualClock(now: Fix.t0))
        let config: [String: JSONValue] = ["mode": "get", "device_id": "any", "capability": "temperature"]
        let context: [String: JSONValue] = ["flow": ["home_id": .string(Self.beach.id.rawValue)]]
        let beach = try await executor.execute(ExecutorFixture.input(config, context: context)).output
        #expect(beach["readings"]?.arrayValue?.map { $0["device"]?["name"] } == ["Porch Thermometer"])
        #expect(beach["readings"]?[0]?["device"]?["home"] == "Beach House")
        let all = try await executor.execute(ExecutorFixture.input(config)).output
        #expect(all["readings"]?.arrayValue?.map { $0["device"]?["name"] } == [
            "Office Thermometer",
            "Porch Thermometer",
        ])
    }
}
