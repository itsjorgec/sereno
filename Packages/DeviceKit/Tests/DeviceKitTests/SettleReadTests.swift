// SettleReadTests — the fast on/off fix (ADR 0025, 2026-11-16 note): a settle read after a notification publishes
// a change HomeKit never notified, and a read that started before the latest notification never overwrites it,
// neither in the tracker nor in the hub.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Settle read and stale-read guard")
struct SettleReadTests {
    typealias Char = HAPCharacteristic

    static let t0 = Date(timeIntervalSince1970: 1000)
    static let lamp = DeviceID(backend: "homekit", accessory: "LAMP", service: "SVC-LIGHT")
    static let onRef = HAPCharacteristicRef(accessory: "LAMP", service: "SVC-LIGHT", characteristic: Char.on)

    /// The lamp after a notified off: `on_off` false is its last published value.
    static func lampOff() -> HomeKitStateTracker {
        var tracker = HomeKitStateTracker()
        tracker.load([HAP.lamp()])
        _ = tracker.characteristicUpdated(false, for: onRef, at: t0)
        return tracker
    }

    @Test("HomeKit notifies on but never off: the settle read publishes off as a normal stateChanged")
    func settleReadPublishesMissedOff() {
        var tracker = Self.lampOff()
        _ = tracker.characteristicUpdated(true, for: Self.onRef, at: Self.t0.addingTimeInterval(1))
        #expect(tracker.settles(Self.onRef))

        let started = tracker.notificationCount(Self.onRef)
        let ids = tracker.recordRead(false, for: Self.onRef, startedAt: started, at: Self.t0.addingTimeInterval(3))
        let events = tracker.reconcile(ids, at: Self.t0.addingTimeInterval(3))

        #expect(ids == [Self.lamp])
        #expect(events == [.stateChanged(
            device: Self.lamp, capability: .onOff, value: false, previous: true, at: Self.t0.addingTimeInterval(3)
        )])
        #expect(tracker.lastKnownValue(Self.lamp, .onOff) == false)
    }

    @Test("the off notification reads back the stale on (an equal value, dropped): the settle read publishes off")
    func settleReadAfterAnUnchangedNotification() {
        var tracker = Self.lampOff()
        _ = tracker.characteristicUpdated(true, for: Self.onRef, at: Self.t0.addingTimeInterval(1))
        #expect(tracker.characteristicUpdated(true, for: Self.onRef, at: Self.t0.addingTimeInterval(1)).isEmpty)

        let started = tracker.notificationCount(Self.onRef)
        let ids = tracker.recordRead(false, for: Self.onRef, startedAt: started, at: Self.t0.addingTimeInterval(3))
        #expect(tracker.reconcile(ids, at: Self.t0.addingTimeInterval(3)).map(\.stateValue) == [false])
    }

    @Test("a settle read that agrees with the notification publishes nothing")
    func settleReadThatAgrees() {
        var tracker = Self.lampOff()
        let started = tracker.notificationCount(Self.onRef)
        let ids = tracker.recordRead(false, for: Self.onRef, startedAt: started, at: Self.t0.addingTimeInterval(2))
        #expect(tracker.reconcile(ids, at: Self.t0.addingTimeInterval(2)).isEmpty)
    }

    @Test("a read that started before the latest notification is ignored; the notified value stands")
    func staleReadIsIgnored() {
        var tracker = Self.lampOff()
        let started = tracker.notificationCount(Self.onRef)
        // The read is out; meanwhile HomeKit notifies on.
        _ = tracker.characteristicUpdated(true, for: Self.onRef, at: Self.t0.addingTimeInterval(1))
        // The read comes back with the value from before the notification.
        let ids = tracker.recordRead(false, for: Self.onRef, startedAt: started, at: Self.t0.addingTimeInterval(2))

        #expect(ids.isEmpty)
        #expect(tracker.reconcile([Self.lamp], at: Self.t0.addingTimeInterval(2)).isEmpty)
        #expect(tracker.value(of: Self.lamp, .onOff) == true)
        #expect(tracker.lastKnownValue(Self.lamp, .onOff) == true)
    }

    @Test("notifications are counted per characteristic: one on brightness does not void a read of on")
    func countsArePerCharacteristic() {
        var tracker = Self.lampOff()
        let started = tracker.notificationCount(Self.onRef)
        let brightness = HAPCharacteristicRef(accessory: "LAMP", service: "SVC-LIGHT", characteristic: Char.brightness)
        _ = tracker.characteristicUpdated(80, for: brightness, at: Self.t0.addingTimeInterval(1))
        #expect(tracker.recordRead(true, for: Self.onRef, startedAt: started, at: Self.t0) == [Self.lamp])
    }

    @Test("settle reads: state characteristics of reachable accessories only, never a button, never unreadable")
    func settleTargets() {
        var tracker = HomeKitStateTracker()
        let button = HAP.accessory("BTN", name: "Button", room: nil, [
            HAP.service("SVC-BTN", HAPService.statelessProgrammableSwitch, [
                HAP.char(Char.programmableSwitchEvent, .null, readable: true),
            ]),
        ])
        tracker.load([HAP.lamp(), HAP.lamp("DARK", reachable: false), button])
        #expect(tracker.settles(Self.onRef))
        #expect(!tracker.settles(HAPCharacteristicRef(
            accessory: "DARK",
            service: "SVC-LIGHT",
            characteristic: Char.on
        )))
        #expect(!tracker.settles(HAPCharacteristicRef(
            accessory: "BTN", service: "SVC-BTN", characteristic: Char.programmableSwitchEvent
        )))
        #expect(!tracker.settles(HAPCharacteristicRef(
            accessory: "LAMP",
            service: "SVC-INFO",
            characteristic: Char.name
        )))
    }

    @Test("hub: a read that returns after a newer stateChanged does not overwrite lastKnownValue")
    func hubStaleReadIsIgnored() async throws {
        let backend = GatedReadBackend()
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let isChange: @Sendable (DeviceEvent) -> Bool = {
            if case .stateChanged = $0 {
                true
            } else {
                false
            }
        }
        let first = await hub.events()
        await backend.emit(.stateChanged(
            device: Self.lamp,
            capability: .onOff,
            value: false,
            previous: true,
            at: Self.t0
        ))
        #expect(await firstEvent(in: first, where: isChange) != nil)

        let read = Task { try await hub.read(Self.lamp, .onOff) }
        try await waitFor("the read to reach the backend") { await backend.reading }
        let second = await hub.events()
        await backend.emit(.stateChanged(
            device: Self.lamp,
            capability: .onOff,
            value: true,
            previous: false,
            at: Self.t0
        ))
        #expect(await firstEvent(in: second, where: isChange) != nil)
        await backend.release(with: false)

        #expect(try await read.value == false, "the caller still gets what it read")
        #expect(await hub.lastKnownValue(Self.lamp, .onOff) == true)
    }

    @Test("hub: a read with no change meanwhile updates lastKnownValue")
    func hubFreshReadIsKept() async throws {
        let backend = GatedReadBackend()
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let read = Task { try await hub.read(Self.lamp, .onOff) }
        try await waitFor("the read to reach the backend") { await backend.reading }
        await backend.release(with: true)
        _ = try await read.value
        #expect(await hub.lastKnownValue(Self.lamp, .onOff) == true)
    }
}

private extension DeviceEvent {
    var stateValue: JSONValue? {
        if case let .stateChanged(_, _, value, _, _) = self {
            return value
        }
        return nil
    }
}

/// A backend whose `read` waits until the test releases it with a value; `emit` sends an event.
private actor GatedReadBackend: DeviceBackend {
    nonisolated let id = "homekit"
    nonisolated let events: AsyncStream<DeviceEvent>
    private let continuation: AsyncStream<DeviceEvent>.Continuation
    private var waiter: CheckedContinuation<JSONValue, Never>?

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    var reading: Bool {
        waiter != nil
    }

    func connect() async throws {}

    func devices() async throws -> [Device] {
        [makeDevice(id: SettleReadTests.lamp, capabilities: [.onOff], state: ["on_off": true])]
    }

    func read(_: DeviceID, _: Capability) async throws -> JSONValue {
        await withCheckedContinuation { waiter = $0 }
    }

    func write(_: DeviceID, _: Capability, _ value: JSONValue) async throws -> JSONValue {
        value
    }

    func emit(_ event: DeviceEvent) {
        continuation.yield(event)
    }

    func release(with value: JSONValue) {
        waiter?.resume(returning: value)
        waiter = nil
    }
}

/// Polls `condition` every 2 ms of wall time until it holds or `testWaitLimit` passes.
private func waitFor(_ what: String, _ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + testWaitLimit
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try await Task.sleep(for: .milliseconds(2))
    }
    Issue.record("Timed out waiting for \(what)")
}
