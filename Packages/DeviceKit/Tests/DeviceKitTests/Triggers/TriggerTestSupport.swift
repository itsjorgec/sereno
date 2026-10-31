// TriggerTestSupport — a SimulatedBackend + DeviceHub + ManualClock harness for DeviceEventSource tests
// (PRD §7.1 T1, ADR 0025 §3). Nothing sleeps on the wall clock.

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend

/// Collects fires and lets a test wait until a predicate over them holds.
actor FireRecorder {
    private(set) var fires: [DeviceTriggerFire] = []
    private var waiters: [(predicate: @Sendable ([DeviceTriggerFire]) -> Bool, CheckedContinuation<Void, Never>)] = []

    func record(_ fire: DeviceTriggerFire) {
        fires.append(fire)
        var pending: [(predicate: @Sendable ([DeviceTriggerFire]) -> Bool, CheckedContinuation<Void, Never>)] = []
        for waiter in waiters {
            if waiter.predicate(fires) {
                waiter.1.resume()
            } else {
                pending.append(waiter)
            }
        }
        waiters = pending
    }

    func waitUntil(_ predicate: @escaping @Sendable ([DeviceTriggerFire]) -> Bool) async {
        if predicate(fires) {
            return
        }
        await withCheckedContinuation { waiters.append((predicate, $0)) }
    }
}

enum TriggerFixture {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z
    static let lampID = DeviceID(backend: "sim", accessory: "lamp", service: "1")
    static let sensorID = DeviceID(backend: "sim", accessory: "sensor", service: "1")
    static let sentinelID = DeviceID(backend: "sim", accessory: "sentinel", service: "1")
    static let sentinelCapability = Capability.custom("sentinel")
    static let bathID = DeviceID(backend: "sim", accessory: "bath", service: "1")
}

/// A connected hub over one simulated backend with a lamp, a sensor and a sentinel device, plus a started
/// source whose handler records every fire. A sentinel trigger (`changed` on the sentinel device) lets
/// ``settle()`` prove every earlier event has been processed: the source consumes events in order.
struct TriggerHarness {
    typealias Fix = TriggerFixture

    let backend: SimulatedBackend
    let hub: DeviceHub
    let clock: ManualClock
    let recorder: FireRecorder
    let source: DeviceEventSource
    let flowID = FlowID()
    let sentinelActionID = ActionID()

    /// `temperature` is the sensor's initial temperature; `nil` leaves it unknown. `extra` devices join the
    /// backend after the three standard ones.
    static func make(temperature: JSONValue? = 20, extra: [Device] = []) async throws -> TriggerHarness {
        var sensorState: [String: JSONValue] = ["motion": false]
        if let temperature {
            sensorState["temperature"] = temperature
        }
        let devices = [
            makeDevice(
                id: Fix.lampID, name: "Lamp", room: "Living Room", type: .light,
                capabilities: [.onOff, .brightness], state: ["on_off": true, "brightness": 40]
            ),
            makeDevice(
                id: Fix.sensorID,
                name: "Sensor",
                type: .sensor,
                capabilities: [.temperature, .motion],
                state: sensorState
            ),
            makeDevice(
                id: Fix.sentinelID,
                name: "Sentinel",
                capabilities: [Fix.sentinelCapability],
                state: [Fix.sentinelCapability.stringValue: 0]
            ),
        ] + extra
        let backend = SimulatedBackend(id: "sim", devices: devices)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        let clock = ManualClock(now: Fix.t0)
        let recorder = FireRecorder()
        let source = DeviceEventSource(hub: hub, clock: clock) { await recorder.record($0) }
        let harness = TriggerHarness(backend: backend, hub: hub, clock: clock, recorder: recorder, source: source)
        try await harness.source.register(
            flowID: harness.flowID, actionID: harness.sentinelActionID, slug: "sentinel",
            config: ["device_id": .string(Fix.sentinelID.rawValue), "capability": "custom(sentinel)"]
        )
        await source.start()
        return harness
    }

    @discardableResult
    func register(_ config: [String: JSONValue], slug: Slug = "watch", id: ActionID = ActionID()) async throws
        -> ActionID
    {
        try await source.register(flowID: flowID, actionID: id, slug: slug, config: config)
        return id
    }

    /// Simulates a `stateChanged` stamped with the clock's time.
    func change(_ device: DeviceID, _ capability: Capability, _ value: JSONValue, previous: JSONValue? = nil) async {
        let now = await clock.now
        await backend.simulate(.stateChanged(
            device: device,
            capability: capability,
            value: value,
            previous: previous,
            at: now
        ))
    }

    /// Waits until every event sent so far has been processed, then returns the non-sentinel fires.
    func settle() async -> [DeviceTriggerFire] {
        let sentinel = sentinelActionID
        let before = await recorder.fires.count { $0.actionID == sentinel }
        await change(Fix.sentinelID, Fix.sentinelCapability, .number(Double(before + 1)))
        await recorder.waitUntil { fires in fires.count { $0.actionID == sentinel } > before }
        return await recorder.fires.filter { $0.actionID != sentinel }
    }
}
