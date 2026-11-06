import DeviceKit
import FlowEngine
import Foundation
import Testing

/// Device Event triggers on an event-like capability (`button`, `Capability.ValueKind.event`): every press is a
/// new event, so a repeated value is never "unchanged" (PRD §7.1 T1, ADR 0025 §3). Stateful capabilities keep
/// `only_if_changed` and `changed` as they are.
@Suite("DeviceEventSource button presses", .timeLimit(.minutes(1)))
struct DeviceEventSourceButtonTests {
    typealias Fix = TriggerFixture

    static let buttonID = DeviceID(backend: "sim", accessory: "button", service: "1")
    static let single: JSONValue = ["press": "single"]
    static let double: JSONValue = ["press": "double"]

    /// A harness with a button device; `cached` is the last press HomeKit reports for it (its state).
    static func harness(cached: JSONValue? = nil) async throws -> TriggerHarness {
        var state: [String: JSONValue] = [:]
        state["button"] = cached
        let button = makeDevice(id: buttonID, name: "Button", type: .button, capabilities: [.button], state: state)
        return try await TriggerHarness.make(extra: [button])
    }

    static func button(_ extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        ["device_id": .string(buttonID.rawValue), "capability": "button"].merging(extra) { $1 }
    }

    @Test("two identical presses fire a default trigger twice")
    func repeatedPressFiresTwice() async throws {
        let harness = try await Self.harness()
        try await harness.register(Self.button())
        await harness.change(Self.buttonID, .button, Self.single)
        await harness.change(Self.buttonID, .button, Self.single)
        let fires = await harness.settle()
        #expect(fires.count == 2)
        #expect(fires.last?.event["value"] == Self.single)
        #expect(fires.last?.event["previous_value"] == Self.single)
    }

    @Test("a press equal to the cached last press fires")
    func pressEqualToCachedFires() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button())
        await harness.change(Self.buttonID, .button, Self.single)
        #expect(await harness.settle().count == 1)
    }

    @Test("changed with only_if_changed off fires on a repeated press")
    func changedWithoutOnlyIfChanged() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button(["condition": "changed", "only_if_changed": false]))
        await harness.change(Self.buttonID, .button, Self.single)
        await harness.change(Self.buttonID, .button, Self.single)
        #expect(await harness.settle().count == 2)
    }

    @Test("equals on a press fires on every matching press and not on others")
    func equalsRepeated() async throws {
        let harness = try await Self.harness()
        try await harness.register(Self.button(["condition": "equals", "value": Self.single]))
        await harness.change(Self.buttonID, .button, Self.single)
        await harness.change(Self.buttonID, .button, Self.double)
        await harness.change(Self.buttonID, .button, Self.single)
        await harness.change(Self.buttonID, .button, Self.single)
        #expect(await harness.settle().count == 3)
    }

    @Test("a debounced trigger fires once for presses that end on the press before the window")
    func debouncedRepeatFires() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button(["debounce_ms": 250]))
        await harness.change(Self.buttonID, .button, Self.single)
        await harness.waitForWindow(closingAt: Fix.t0.addingTimeInterval(0.25))
        await harness.change(Self.buttonID, .button, Self.single)
        #expect(await harness.settle().isEmpty)
        await harness.clock.advance(by: 0.25)
        await harness.recorder
            .waitUntil("a fire of the watch trigger") { fires in fires.contains { $0.slug == "watch" } }
        #expect(await harness.settle().count == 1)
    }

    // MARK: - Reconcile (ADR 0025 §3: a press has no state to reconcile)

    /// Stops the source, sends `press` while it is stopped, waits for the hub to see it, then starts the
    /// source again and reconciles, as the app does after a wake or reconnect.
    static func missWhileStopped(_ press: JSONValue, in harness: TriggerHarness) async throws {
        await harness.source.stop()
        let observer = await harness.hub.events()
        await harness.change(buttonID, .button, press)
        let seen = await firstEvent(in: observer, timeout: .seconds(2)) { event in
            if case .stateChanged(buttonID, .button, press, _, _) = event {
                return true
            }
            return false
        }
        try #require(seen != nil, "the hub never saw the press sent while the source was stopped")
        await harness.clock.advance(by: 30)
        await harness.source.start()
        await harness.source.reconcile()
    }

    @Test("a press missed while stopped, unlike the last one seen, does not fire late on reconcile")
    func missedDifferentPressNotFiredLate() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button())
        try await harness.register(Self.button(["condition": "equals", "value": Self.double]), slug: "double")
        try await Self.missWhileStopped(Self.double, in: harness)
        #expect(await harness.settle().isEmpty)

        // The next real press fires once, with the missed press as its previous value.
        await harness.change(Self.buttonID, .button, Self.single)
        let fires = await harness.settle()
        #expect(fires.map(\.slug) == ["watch"])
        #expect(fires.first?.event["previous_value"] == Self.double)
    }

    @Test("a press missed while stopped, equal to the last one seen, does not fire on reconcile")
    func missedEqualPressNotFired() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button())
        try await Self.missWhileStopped(Self.single, in: harness)
        #expect(await harness.settle().isEmpty)
    }

    @Test("reconciling again and again never fires a button")
    func reconcileNeverFiresButton() async throws {
        let harness = try await Self.harness(cached: Self.single)
        try await harness.register(Self.button())
        await harness.change(Self.buttonID, .button, Self.double)
        #expect(await harness.settle().count == 1)
        for _ in 0 ..< 3 {
            await harness.source.reconcile()
        }
        await harness.source.stop()
        await harness.source.start()
        await harness.source.reconcile()
        #expect(await harness.settle().count == 1)
        await harness.change(Self.buttonID, .button, Self.double)
        #expect(await harness.settle().count == 2)
    }

    @Test("a light reported on twice still fires only once with the defaults")
    func statefulRepeatDropped() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(["device_id": .string(Fix.lampID.rawValue), "capability": "on_off"])
        await harness.change(Fix.lampID, .onOff, false)
        await harness.change(Fix.lampID, .onOff, false)
        #expect(await harness.settle().count == 1)
    }

    @Test("a light reported on again does not fire equals with only_if_changed on")
    func statefulEqualsRepeatDropped() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register([
            "device_id": .string(Fix.lampID.rawValue), "capability": "on_off", "condition": "equals", "value": true,
        ])
        await harness.change(Fix.lampID, .onOff, true)
        await harness.change(Fix.lampID, .onOff, true)
        #expect(await harness.settle().isEmpty)
    }
}
