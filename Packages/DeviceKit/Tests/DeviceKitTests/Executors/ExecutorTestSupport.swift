// ExecutorTestSupport — hubs, a scripted backend and ExecutionInputs for DeviceActionExecutor tests
// (PRD §7.2 A2, ADR 0025 §4). Nothing sleeps on the wall clock.

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend

/// A backend whose writes emit nothing, so the executor must fall back to a read — or emit a scripted
/// confirmation, or fail. Its single `events` stream is consumed by the hub's pump.
actor ScriptedBackend: DeviceBackend {
    enum Mode {
        /// Stores the value; emits no event.
        case silent
        /// Ignores the write; emits no event (read-back returns the old value).
        case stubborn
        /// Stores nothing; emits a `stateChanged` carrying this value instead.
        case echo(JSONValue)
        /// Throws this error from `write`.
        case failing(DeviceError)
        /// Rounds a number to a multiple of `step` like a stepped HomeKit characteristic (ADR 0034 §6), stores it and
        /// returns it as written; emits a `stateChanged` with it when `notify`.
        case snapping(step: Double, notify: Bool)
        /// Never returns until the writing task is cancelled (a HomeKit write whose callback never comes).
        case hanging
    }

    nonisolated let id: String
    nonisolated let events: AsyncStream<DeviceEvent>
    private let continuation: AsyncStream<DeviceEvent>.Continuation
    private var device: Device
    private let mode: Mode
    /// `.hanging` writes that reached this backend (the hub has them in flight).
    private(set) var hangingWrites = 0

    init(device: Device, mode: Mode) {
        id = device.id.backend
        self.device = device
        self.mode = mode
        (events, continuation) = AsyncStream.makeStream(of: DeviceEvent.self)
    }

    func connect() async throws {}

    func devices() async throws -> [Device] {
        [device]
    }

    func read(_: DeviceID, _ cap: Capability) async throws -> JSONValue {
        device.value(of: cap) ?? .null
    }

    func write(_ target: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        switch mode {
        case .silent:
            device.state[cap.stringValue] = value
        case .stubborn:
            break
        case let .echo(echoed):
            continuation.yield(.stateChanged(device: target, capability: cap, value: echoed, previous: nil, at: Date()))
        case let .failing(error):
            throw error
        case .hanging:
            hangingWrites += 1
            try await Task.sleep(for: .seconds(1_000_000))
        case let .snapping(step, notify):
            let snapped = JSONValue.number(((value.doubleValue ?? 0) / step).rounded() * step)
            device.state[cap.stringValue] = snapped
            if notify {
                continuation.yield(.stateChanged(
                    device: target,
                    capability: cap,
                    value: snapped,
                    previous: nil,
                    at: Date()
                ))
            }
            return snapped
        }
        return value
    }

    /// Emits `event` as if the accessory had reported it (a late notification).
    func emit(_ event: DeviceEvent) {
        continuation.yield(event)
    }
}

enum ExecutorFixture {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z
    static let lampID = fixtureID("000000000002", "00000043")
    static let motionID = fixtureID("000000000001", "00000085")
    static let tvPlugID = fixtureID("000000000004", "00000047")
    static let kitchenID = fixtureID("000000000008", "00000043")
    static let humidifierID = fixtureID("000000000013", "000000BD")
    static let quietID = DeviceID(backend: "quiet", accessory: "dimmer", service: "1")

    static func fixtureID(_ accessory: String, _ service: String) -> DeviceID {
        DeviceID(
            backend: "homekit",
            accessory: "6C1E2A7B-4F3D-4C8A-9E21-" + accessory,
            service: service + "-0000-1000-8000-0026BB765291"
        )
    }

    /// A connected hub over `Fixtures/devices.json`, registered under the `homekit` backend id the ids use.
    static func fixtureHub() async throws -> DeviceHub {
        let hub = DeviceHub()
        try await hub.register(SimulatedBackend(id: "homekit", snapshotData: SimulatedBackendTests.loadFixtureData()))
        await hub.connectAll()
        return hub
    }

    /// A connected hub over one `ScriptedBackend` dimmer at brightness 10.
    static func scriptedHub(_ mode: ScriptedBackend.Mode) async -> DeviceHub {
        await scripted(mode).hub
    }

    /// A connected hub over one `ScriptedBackend` dimmer at brightness 10, and that backend.
    static func scripted(_ mode: ScriptedBackend.Mode) async -> (hub: DeviceHub, backend: ScriptedBackend) {
        let dimmer = makeDevice(
            id: quietID,
            name: "Dimmer",
            room: "Den",
            capabilities: [.onOff, .brightness],
            state: ["on_off": true, "brightness": 10]
        )
        let backend = ScriptedBackend(device: dimmer, mode: mode)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return (hub, backend)
    }

    static func input(_ config: [String: JSONValue], context: [String: JSONValue] = [:]) -> ExecutionInput {
        let action = Action(slug: "set_light", type: .deviceAction, name: "Set light", config: config)
        let flow = Flow(slug: "unit", name: "Unit", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: t0)
        return ExecutionInput(flow: flow, action: action, event: .null, context: context, run: run, attempt: 1)
    }

    static func config(_ id: DeviceID, _ capability: String, _ value: JSONValue) -> [String: JSONValue] {
        ["device_id": .string(id.rawValue), "capability": .string(capability), "value": value]
    }
}
