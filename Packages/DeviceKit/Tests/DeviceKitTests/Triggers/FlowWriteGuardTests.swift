// FlowWriteGuardTests — `ignore_flow_writes` on the Device Event trigger (ADR 0040 §7): the hub attributes a change to
// a `.flow` write by device, capability, value and a 5 s window on the injected clock; the source suppresses only the
// fire. Nothing sleeps on the wall clock.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Flow-write guard (ADR 0040 §7)", .timeLimit(.minutes(1)))
struct FlowWriteGuardTests {
    typealias Fix = TriggerFixture

    static func lamp(_ capability: String, ignore: Bool?) -> [String: JSONValue] {
        var config: [String: JSONValue] = ["device_id": .string(Fix.lampID.rawValue), "capability": .string(capability)]
        config["ignore_flow_writes"] = ignore.map(JSONValue.bool)
        return config
    }

    static func slugs(_ fires: [DeviceTriggerFire]) -> [Slug] {
        fires.map(\.slug)
    }

    // MARK: - SimulatedBackend

    @Test("a .flow write's change does not fire a guarded trigger and does fire an unguarded one (off by default)")
    func flowWriteSuppressedOnlyWhenOn() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lamp("on_off", ignore: true), slug: "guarded")
        try await harness.register(Self.lamp("on_off", ignore: nil), slug: "default")
        try await harness.register(Self.lamp("on_off", ignore: false), slug: "off")
        try await harness.hub.write(Fix.lampID, .onOff, false, origin: .flow)
        let fires = await harness.settle()
        #expect(Self.slugs(fires).sorted() == ["default", "off"])
    }

    @Test("a .user write (the device page) and the default origin fire both")
    func userWriteFiresBoth() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lamp("on_off", ignore: true), slug: "guarded")
        try await harness.register(Self.lamp("on_off", ignore: nil), slug: "default")
        try await harness.hub.write(Fix.lampID, .onOff, false, origin: .user)
        try await harness.hub.write(Fix.lampID, .onOff, true)
        let fires = await harness.settle()
        #expect(Self.slugs(fires).sorted() == ["default", "default", "guarded", "guarded"])
    }

    @Test("a change to a different value than the Flow wrote fires both")
    func differentValueFiresBoth() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lamp("brightness", ignore: true), slug: "guarded")
        try await harness.register(Self.lamp("brightness", ignore: nil), slug: "default")
        try await harness.hub.write(Fix.lampID, .brightness, 60, origin: .flow)
        await harness.change(Fix.lampID, .brightness, 70)
        let fires = await harness.settle()
        #expect(fires.map { "\($0.slug)=\($0.event["value"] ?? .null)" }.sorted() == [
            "default=60", "default=70", "guarded=70",
        ])
    }

    @Test("one write explains one change: the next same-value change is not swallowed")
    func slotConsumedOnce() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(
            Self.lamp("brightness", ignore: true).merging([
                "condition": "equals", "value": 60, "only_if_changed": false,
            ]) { $1 },
            slug: "guarded"
        )
        try await harness.hub.write(Fix.lampID, .brightness, 60, origin: .flow)
        await harness.change(Fix.lampID, .brightness, 60)
        let fires = await harness.settle()
        #expect(Self.slugs(fires) == ["guarded"])
    }

    @Test("previous_value of the next fire is the swallowed value")
    func previousValueIsSwallowedValue() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lamp("brightness", ignore: true), slug: "guarded")
        try await harness.hub.write(Fix.lampID, .brightness, 60, origin: .flow)
        await harness.change(Fix.lampID, .brightness, 80)
        let fires = await harness.settle()
        let fire = try #require(fires.first)
        #expect(fires.count == 1)
        #expect(fire.event["value"] == 80)
        #expect(fire.event["previous_value"] == 60)
    }

    @Test("a Device Action writes with the .flow origin")
    func deviceActionWritesAsFlow() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(Self.lamp("on_off", ignore: true), slug: "guarded")
        try await harness.register(Self.lamp("on_off", ignore: nil), slug: "default")
        let executor = DeviceActionExecutor(hub: harness.hub, clock: harness.clock)
        let config: [String: JSONValue] = [
            "device_id": .string(Fix.lampID.rawValue), "capability": "on_off", "value": false, "verify": false,
        ]
        _ = try await executor.execute(ExecutorFixture.input(config))
        let fires = await harness.settle()
        #expect(Self.slugs(fires) == ["default"])
    }

    // MARK: - Timing, on a backend whose write announces nothing (the notification is emitted by hand)

    @Test("the Flow's value arriving within 5 s is swallowed; 5.1 s later it fires both")
    func window() async throws {
        let rig = try await QuietRig.make(.silent)
        try await rig.register(ignore: true, slug: "guarded")
        try await rig.register(ignore: false, slug: "plain")
        try await rig.hub.write(rig.dimmer, .brightness, 60, origin: .flow)
        await rig.clock.advance(by: 4.9)
        await rig.notify(60, previous: 10)
        #expect(await Self.slugs(rig.settle()) == ["plain"])

        try await rig.hub.write(rig.dimmer, .brightness, 70, origin: .flow)
        await rig.clock.advance(by: 5.1)
        await rig.notify(70, previous: 60)
        #expect(await Self.slugs(rig.settle()).sorted() == ["guarded", "plain", "plain"])
    }

    @Test("known miss: a person setting the Flow's value within 5 s is swallowed (pinned on purpose)")
    func humanSameValueInsideWindowIsSwallowed() async throws {
        let rig = try await QuietRig.make(.silent)
        try await rig.register(ignore: true, slug: "guarded")
        try await rig.register(ignore: false, slug: "plain")
        // The Flow's write produced no notification; 2 s later a person sets the same value at the switch.
        try await rig.hub.write(rig.dimmer, .brightness, 60, origin: .flow)
        await rig.clock.advance(by: 2)
        await rig.notify(60, previous: 10)
        #expect(await Self.slugs(rig.settle()) == ["plain"])
    }

    @Test("a snapped write is matched by the as-written value, not the requested one")
    func snappedWriteMatchesWrittenValue() async throws {
        let rig = try await QuietRig.make(.snapping(step: 10, notify: true))
        try await rig.register(ignore: true, slug: "guarded")
        try await rig.register(ignore: false, slug: "plain")
        let written = try await rig.hub.write(rig.dimmer, .brightness, 37, origin: .flow)
        #expect(written == 40)
        #expect(await Self.slugs(rig.settle()) == ["plain"])
    }

    @Test("attributedToFlow: the matching change once, never a .user write's change or another kind of event")
    func hubAttribution() async throws {
        let rig = try await QuietRig.make(.silent)
        let change = { (value: JSONValue, second: Double) in
            DeviceEvent.stateChanged(
                device: rig.dimmer, capability: .brightness, value: value, previous: nil,
                at: TriggerFixture.t0.addingTimeInterval(second)
            )
        }
        try await rig.hub.write(rig.dimmer, .brightness, 60, origin: .flow)
        let byFlow = change(60, 1)
        let repeated = change(60, 2)
        await rig.backend.emit(byFlow)
        await rig.backend.emit(repeated)
        await rig.settle()
        #expect(await rig.hub.attributedToFlow(byFlow))
        #expect(await rig.hub.attributedToFlow(repeated) == false)

        try await rig.hub.write(rig.dimmer, .brightness, 70, origin: .user)
        let afterUser = change(70, 3)
        await rig.backend.emit(afterUser)
        await rig.settle()
        #expect(await rig.hub.attributedToFlow(afterUser) == false)
        #expect(await rig.hub.attributedToFlow(.deviceRemoved(rig.dimmer)) == false)
    }

    @Test("a .flow write that never returns holds a guarded change at most the window, then the trigger fires")
    func hangingWriteBoundedWait() async throws {
        let rig = try await QuietRig.make(.hanging)
        try await rig.register(ignore: true, slug: "guarded")
        let hub = rig.hub
        let dimmer = rig.dimmer
        let write = Task { try await hub.write(dimmer, .brightness, 60, origin: .flow) }
        defer { write.cancel() }
        // The write is in flight once the hub holds it; the change it might explain is announced meanwhile.
        let started = ContinuousClock.now
        while await rig.backend.hangingWrites == 0, ContinuousClock.now - started < testWaitLimit {
            await Task.yield()
        }
        #expect(await rig.backend.hangingWrites == 1)
        await rig.notify(60, previous: 10)
        await waitForSleeper(on: rig.clock, deadline: TriggerFixture.t0.addingTimeInterval(5))
        #expect(await rig.recorder.fires.isEmpty)
        await rig.clock.advance(by: 5)
        #expect(await Self.slugs(rig.settle()) == ["guarded"])
    }
}

/// A hub over one `ScriptedBackend` dimmer (brightness 10) on a `ManualClock`, a started source, and a barrier
/// trigger on the dimmer's `on_off`: the backend has one event stream, so a barrier fire proves every earlier
/// notification was processed.
struct QuietRig {
    let backend: ScriptedBackend
    let hub: DeviceHub
    let clock: ManualClock
    let recorder: FireRecorder
    let source: DeviceEventSource
    let dimmer = ExecutorFixture.quietID
    private let flowID = FlowID()

    static func make(_ mode: ScriptedBackend.Mode) async throws -> QuietRig {
        let device = makeDevice(
            id: ExecutorFixture.quietID, name: "Dimmer", capabilities: [.onOff, .brightness],
            state: ["on_off": false, "brightness": 10]
        )
        let backend = ScriptedBackend(device: device, mode: mode)
        let clock = ManualClock(now: TriggerFixture.t0)
        let hub = DeviceHub(clock: clock)
        await hub.register(backend)
        await hub.connectAll()
        let recorder = FireRecorder()
        let source = DeviceEventSource(hub: hub, clock: clock) { await recorder.record($0) }
        let rig = QuietRig(backend: backend, hub: hub, clock: clock, recorder: recorder, source: source)
        try await source.register(
            flowID: rig.flowID, actionID: ActionID(), slug: "barrier",
            config: ["device_id": .string(device.id.rawValue), "capability": "on_off"]
        )
        await source.start()
        return rig
    }

    func register(ignore: Bool, slug: Slug) async throws {
        try await source.register(
            flowID: flowID, actionID: ActionID(), slug: slug,
            config: [
                "device_id": .string(dimmer.rawValue), "capability": "brightness", "ignore_flow_writes": .bool(ignore),
            ]
        )
    }

    /// Emits the dimmer's brightness notification, stamped with the clock's time.
    func notify(_ value: JSONValue, previous: JSONValue?) async {
        let now = await clock.now
        await backend.emit(.stateChanged(
            device: dimmer, capability: .brightness, value: value, previous: previous, at: now
        ))
    }

    /// Flips the barrier and waits until it fired; returns the non-barrier fires so far, in order.
    @discardableResult
    func settle(sourceLocation: SourceLocation = #_sourceLocation) async -> [DeviceTriggerFire] {
        let before = await recorder.fires.count { $0.slug == "barrier" }
        let now = await clock.now
        await backend.emit(.stateChanged(
            device: dimmer, capability: .onOff, value: .bool(before % 2 == 0), previous: nil, at: now
        ))
        await recorder.waitUntil("barrier #\(before + 1)", sourceLocation: sourceLocation) { fires in
            fires.count { $0.slug == "barrier" } > before
        }
        return await recorder.fires.filter { $0.slug != "barrier" }
    }
}
