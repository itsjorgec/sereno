// DeviceActionExecutor — A2 Device Action (PRD §7.2 A2; ADR 0023 §5, ADR 0025 §4).

import FlowEngine
import Foundation

/// Writes a rendered value to a capability on one or more devices through the `DeviceHub` and verifies it
/// (PRD §7.2 A2, ADR 0025 §4).
///
/// For each target, in order: the device must be known to the hub (`device_not_found`), the capability
/// writable (D-31, `capability_not_writable`), the value valid for it (`invalid_value`), the capability one the
/// device has (`unsupported_capability`), and the device reachable (`device_unreachable`). The executor
/// subscribes to `hub.events()` before writing so the confirmation cannot be missed, writes, and — when
/// `verify` (default true) — waits up to `verifyTimeout` on the injected clock for a `stateChanged` on that
/// device and capability, falling back to one read. **A mismatch is not an error** (ADR 0025 §4): `verified`
/// is `false` and a Flow can branch on it. `verified` compares loosely (numbers vs numeric strings,
/// ``LooseValue``). With `verify: false` nothing is awaited: `confirmed_value` is `null` and `verified` is
/// `false`. `transition_ms` is accepted and ignored — no backend supports transitions yet (ADR 0025 §4).
///
/// Emits `{ device: { id, name, room, type }, capability, requested_value, confirmed_value, verified,
/// latency_ms }`; with `device_ids[]`, `{ "results": [ … ] }` in order, stopping at the first error. A
/// backend's `DeviceError` becomes an `ActionError` with its `code` and `message`.
public struct DeviceActionExecutor: ActionExecutor {
    /// Error codes this executor throws besides a backend `DeviceError`'s own (PRD §7.2 A2).
    public enum Code {
        public static let deviceNotFound = "device_not_found"
        public static let capabilityNotWritable = "capability_not_writable"
        public static let invalidValue = "invalid_value"
        public static let deviceUnreachable = "device_unreachable"
    }

    private let hub: DeviceHub
    private let clock: any SchedulerClock
    private let verifyTimeout: TimeInterval

    public init(hub: DeviceHub, clock: any SchedulerClock, verifyTimeout: TimeInterval = 5) {
        self.hub = hub
        self.clock = clock
        self.verifyTimeout = verifyTimeout
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try Self.decode(input.action.config)
        guard let capability = Capability(string: config.capability) else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "capability is not a known capability."
            )
        }
        let targets = try config.deviceIDs.map { raw throws(ActionError) in
            guard let id = DeviceID(rawValue: raw) else {
                throw ActionError(
                    code: ActionError.RunnerCode.invalidConfig,
                    message: "device_id is not a device id (backend:accessory:service)."
                )
            }
            return id
        }
        let requested = try Template.renderValue(config.value, context: input.context)
        var results: [JSONValue] = []
        for target in targets {
            try Task.checkCancellation()
            try await results.append(write(requested, to: target, capability, verify: config.verify))
        }
        if input.action.config["device_ids"] == nil, let single = results.first {
            return ExecutionResult(output: single)
        }
        return ExecutionResult(output: ["results": .array(results)])
    }

    // MARK: - One target

    private func write(_ value: JSONValue, to id: DeviceID, _ capability: Capability, verify: Bool) async throws
        -> JSONValue
    {
        let device = try await check(value, on: id, capability)
        // Subscribe before writing: the stream buffers the confirmation even if it arrives before we wait.
        let events = verify ? await hub.events() : nil
        let start = await clock.now
        do {
            try await hub.write(id, capability, value)
        } catch let error as DeviceError {
            throw ActionError(code: error.code, message: error.message)
        }
        var confirmed: JSONValue?
        if let events {
            let deadline = start.addingTimeInterval(verifyTimeout)
            confirmed = try await confirmation(events, id, capability, deadline: deadline)
        }
        let end = await clock.now
        return [
            "device": DeviceJSON.summary(id, device),
            "capability": .string(capability.stringValue),
            "requested_value": value,
            "confirmed_value": confirmed ?? .null,
            "verified": .bool(confirmed.map { LooseValue.equal($0, value) } ?? false),
            "latency_ms": .number(max(0, end.timeIntervalSince(start) * 1000).rounded()),
        ]
    }

    /// The pre-write checks, in PRD §7.2 A2 / ADR 0025 §4 order; returns the hub's cached device.
    private func check(_ value: JSONValue, on id: DeviceID, _ capability: Capability) async throws(ActionError)
        -> Device
    {
        guard let device = await hub.device(id) else {
            throw ActionError(code: Code.deviceNotFound, message: "Device not found: \(id)")
        }
        guard capability.isWritable else {
            throw ActionError(
                code: Code.capabilityNotWritable,
                message: "Capability \(capability.stringValue) is not writable"
            )
        }
        guard capability.validate(value) else {
            // The message names the capability, never the value (ADR 0022 §7).
            throw ActionError(code: Code.invalidValue, message: "The value is not valid for \(capability.stringValue)")
        }
        guard device.capabilities.contains(capability) else {
            let error = DeviceError.unsupportedCapability(id, capability)
            throw ActionError(code: error.code, message: error.message)
        }
        guard device.reachable else {
            throw ActionError(code: Code.deviceUnreachable, message: "Device \(id) is unreachable")
        }
        return device
    }

    /// The value confirmed by a `stateChanged` for `id`/`capability` before `deadline`, else by one read.
    /// Throws `CancellationError` when the run is cancelled during the wait.
    private func confirmation(
        _ events: AsyncStream<DeviceEvent>,
        _ id: DeviceID,
        _ capability: Capability,
        deadline: Date
    ) async throws -> JSONValue {
        let clock = clock
        let notified = await withTaskGroup(of: JSONValue?.self) { group in
            group.addTask {
                for await event in events {
                    guard case let .stateChanged(device, changed, value, _, _) = event else { continue }
                    if device == id, changed == capability {
                        return value
                    }
                }
                return nil
            }
            group.addTask {
                try? await clock.sleep(until: deadline)
                return nil
            }
            let first = await group.next()
            group.cancelAll()
            return first.flatMap(\.self)
        }
        try Task.checkCancellation()
        if let notified {
            return notified
        }
        do {
            return try await hub.read(id, capability)
        } catch let error as DeviceError {
            throw ActionError(code: error.code, message: error.message)
        }
    }

    private static func decode(_ config: [String: JSONValue]) throws(ActionError) -> DeviceActionConfig {
        if let decoded = DeviceActionConfig(config: config) {
            return decoded
        }
        let issues = DeviceActionConfig.issues(in: config).map { "\($0.field) \($0.message)" }
        throw ActionError(
            code: ActionError.RunnerCode.invalidConfig,
            message: "The Device Action config is invalid: " + issues.joined(separator: "; ")
        )
    }
}
