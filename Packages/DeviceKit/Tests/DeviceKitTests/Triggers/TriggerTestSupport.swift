// TriggerTestSupport — a SimulatedBackend + DeviceHub + ManualClock harness for DeviceEventSource tests
// (PRD §7.1 T1, ADR 0025 §3). Nothing sleeps on the wall clock; waits are bounded (see `Support.swift`).

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// Collects fires and lets a test wait, boundedly, until a predicate over them holds.
actor FireRecorder {
    private enum Outcome {
        case met, timedOut, cancelled
    }

    private struct Waiter {
        let predicate: @Sendable ([DeviceTriggerFire]) -> Bool
        let continuation: CheckedContinuation<Outcome, Never>
    }

    private(set) var fires: [DeviceTriggerFire] = []
    private var waiters: [Int: Waiter] = [:]
    private var nextWaiter = 0

    func record(_ fire: DeviceTriggerFire) {
        fires.append(fire)
        for (id, waiter) in waiters where waiter.predicate(fires) {
            waiters[id] = nil
            waiter.continuation.resume(returning: .met)
        }
    }

    /// Returns `true` once `predicate` holds over the fires. After `timeout` of wall-clock time, or when the test
    /// is cancelled, it records an issue naming `what` and the fires it had, and returns `false` (never hangs:
    /// the continuation is resumed by the timer or the cancellation handler, see `Support.swift`).
    @discardableResult
    func waitUntil(
        _ what: String,
        timeout: Duration = testWaitLimit,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ predicate: @escaping @Sendable ([DeviceTriggerFire]) -> Bool
    ) async -> Bool {
        if predicate(fires) {
            return true
        }
        let id = nextWaiter
        nextWaiter += 1
        let timer = Task { [weak self] in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            await self?.end(id, .timedOut)
        }
        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Outcome, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: .cancelled)
                } else {
                    waiters[id] = Waiter(predicate: predicate, continuation: continuation)
                }
            }
        } onCancel: {
            Task { await self.end(id, .cancelled) }
        }
        timer.cancel()
        guard outcome == .met else {
            let why = outcome == .timedOut ? "after \(timeout)" : "on cancellation"
            Issue.record(
                "Gave up \(why) waiting for \(what); fires so far: \(describe())",
                sourceLocation: sourceLocation
            )
            return false
        }
        return true
    }

    private func end(_ id: Int, _ outcome: Outcome) {
        waiters.removeValue(forKey: id)?.continuation.resume(returning: outcome)
    }

    private func describe() -> String {
        let items = fires.map { fire in
            let value = fire.event["value"].map { "\($0)" } ?? "?"
            let previous = fire.event["previous_value"].map { "\($0)" } ?? "?"
            return "\(fire.slug) \(previous) -> \(value)"
        }
        return items.isEmpty ? "none" : "[" + items.joined(separator: "; ") + "]"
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
        let clock = ManualClock(now: Fix.t0)
        // The hub shares the clock: its flow-write window (ADR 0040 §7) runs on it.
        let hub = DeviceHub(clock: clock)
        await hub.register(backend)
        await hub.connectAll()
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

    /// Waits until every event sent so far has been processed, then returns the non-sentinel fires. If the
    /// sentinel never fires within ``testWaitLimit`` it records an issue and returns the fires it has.
    func settle(sourceLocation: SourceLocation = #_sourceLocation) async -> [DeviceTriggerFire] {
        let sentinel = sentinelActionID
        let before = await recorder.fires.count { $0.actionID == sentinel }
        await change(Fix.sentinelID, Fix.sentinelCapability, .number(Double(before + 1)))
        await recorder.waitUntil(
            "sentinel change #\(before + 1) (every earlier event processed)",
            sourceLocation: sourceLocation
        ) { fires in fires.count { $0.actionID == sentinel } > before }
        return await recorder.fires.filter { $0.actionID != sentinel }
    }

    /// Waits, boundedly, until the source has a debounce window closing at `deadline` on the manual clock.
    func waitForWindow(closingAt deadline: Date, sourceLocation: SourceLocation = #_sourceLocation) async {
        await waitForSleeper(on: clock, deadline: deadline, sourceLocation: sourceLocation)
    }
}
