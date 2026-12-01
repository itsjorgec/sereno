// DeviceActionExecutor — A2 Device Action (PRD §7.2 A2; ADR 0023 §5, ADR 0025 §4).

import FlowEngine
import Foundation

/// Writes a rendered value to a capability on one or more devices through the `DeviceHub` and verifies it
/// (`mode: "set"`, PRD §7.2 A2, ADR 0025 §4), or reads it (`mode: "get"`, ADR 0033 §2–§3; see
/// `DeviceActionExecutor+Get.swift`).
///
/// For each target, in order: the device must be known to the hub (`device_not_found`), the capability
/// writable (D-109, `capability_not_writable`), the value valid for it and settable on the device's type
/// (`invalid_value`; a Heater-Cooler's `thermostat_mode` takes no `off`, ADR 0034 §5), the capability one the
/// device has (`unsupported_capability`), writable on this device (D-113, `capability_not_writable`, before any
/// write), and the device reachable (`device_unreachable`). A legacy `custom(<UUID>)` that ADR 0034 moved to a
/// standard capability is resolved on each device first (`Device.resolvedCapability`, ADR 0034 §7). The executor
/// subscribes to `hub.events()` before writing so the confirmation cannot be missed, writes, and — when
/// `verify` (default true) — waits up to `verifyTimeout` on the injected clock for a `stateChanged` on that
/// device and capability. While it waits, after `readBackAfter` it reads the value back once (ADR 0026 §7):
/// a read that already equals the value written confirms the write, so a bridge whose notification lags
/// (Hue: ~5 s) confirms in ~1 s; a read that does not match keeps the wait going. Whichever confirms first
/// wins; at the deadline one final read decides. **A mismatch is not an error** (ADR 0025 §4): `verified`
/// is `false` and a Flow can branch on it. `verified` compares the confirmation loosely (numbers vs numeric
/// strings, ``LooseValue``) with the value as written, which the backend returns after snapping and clamping
/// (ADR 0034 §6: `fan_speed` 50 on a 33.3 step is written, confirmed and verified as 66.6); `requested_value`
/// stays the rendered request and the written value is not emitted (PRD §7.2 A2 fixes the shape). With `verify: false`
/// nothing is awaited: `confirmed_value` and `confirmed_by` are `null`
/// and `verified` is `false`. `transition_ms` is accepted and ignored — no backend supports transitions yet
/// (ADR 0025 §4).
///
/// Emits `{ device: { id, name, home, room, type }, capability, requested_value, confirmed_value, confirmed_by,
/// verified, latency_ms }` with `confirmed_by` `"notification"`, `"read"` or `null` (ADR 0026 §7); with
/// `device_ids[]`, `{ "results": [ … ] }` in order, stopping at the first error. A backend's `DeviceError`
/// becomes an `ActionError` with its `code` and `message`.
public struct DeviceActionExecutor: ActionExecutor {
    /// Error codes this executor throws besides a backend `DeviceError`'s own (PRD §7.2 A2).
    public enum Code {
        public static let deviceNotFound = "device_not_found"
        public static let capabilityNotWritable = "capability_not_writable"
        public static let invalidValue = "invalid_value"
        public static let deviceUnreachable = "device_unreachable"
        /// A `get` read that returned no value (ADR 0033 §2): a failed reading, never `value: null` with no error.
        public static let noValue = "no_value"
    }

    /// Which path confirmed a verified write (ADR 0026 §7).
    private enum ConfirmedBy: String {
        case notification
        case read
    }

    /// A value and the path that produced it.
    private struct Confirmation {
        let value: JSONValue
        let by: ConfirmedBy
    }

    /// What one of the verify wait's child tasks ended with.
    private enum WaitStep: Sendable {
        /// A `stateChanged` for the target arrived.
        case notified(JSONValue)
        /// The early read-back returned a value equal to the one written.
        case readMatched(JSONValue)
        /// The early read-back did not confirm (another value, or it failed): keep waiting.
        case readInconclusive
        /// The deadline passed, or the event stream ended.
        case expired
    }

    let hub: DeviceHub
    let clock: any SchedulerClock
    private let verifyTimeout: TimeInterval
    private let readBackAfter: TimeInterval
    let readTimeout: TimeInterval

    /// - Parameters:
    ///   - verifyTimeout: how long to wait for a confirming notification before the final read (ADR 0025 §4).
    ///   - readBackAfter: when, after the write, to read the value back once while still listening (ADR 0026
    ///     §7); a value at or beyond `verifyTimeout` disables the early read.
    ///   - readTimeout: how long a `get` waits for each device's read before it counts as failed (ADR 0033 §2).
    public init(
        hub: DeviceHub,
        clock: any SchedulerClock,
        verifyTimeout: TimeInterval = 5,
        readBackAfter: TimeInterval = 1,
        readTimeout: TimeInterval = 5
    ) {
        self.hub = hub
        self.clock = clock
        self.verifyTimeout = verifyTimeout
        self.readBackAfter = readBackAfter
        self.readTimeout = readTimeout
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let config = try Self.decode(input.action.config)
        guard let capability = Capability(string: config.capability) else {
            throw ActionError(
                code: ActionError.RunnerCode.invalidConfig,
                message: "capability is not a known capability."
            )
        }
        let targets = try Self.deviceIDs(config)
        if config.mode == .get {
            return try await get(config, capability, targets, home: Self.home(of: input))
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

    /// The running Flow's home (ADR 0041 §4, §5): the template context's `flow.home_id`, which the runner fills from
    /// `Flow.homeID`; `nil` for a Flow without a home (and for a runner that does not set it), meaning every device.
    static func home(of input: ExecutionInput) -> HomeID? {
        input.context["flow"]?["home_id"]?.stringValue.map(HomeID.init)
    }

    // MARK: - One target

    private func write(_ value: JSONValue, to id: DeviceID, _ capability: Capability, verify: Bool) async throws
        -> JSONValue
    {
        let (device, capability) = try await check(value, on: id, capability)
        // Subscribe before writing: the stream buffers the confirmation even if it arrives before we wait.
        let events = verify ? await hub.events() : nil
        let start = await clock.now
        // What the backend wrote after snapping / clamping (ADR 0034 §6): the device confirms that, not the request.
        let written: JSONValue
        do {
            written = try await hub.write(id, capability, value, origin: .flow)
        } catch let error as DeviceError {
            throw ActionError(code: error.code, message: error.message)
        }
        var confirmed: Confirmation?
        if let events {
            // A treated capability is confirmed by its custom: that is the slug the backend notifies (ADR 0037 §7).
            let notified = device.backendCapability(for: capability)
            confirmed = try await confirmation(events, id, notified, written: written, start: start)
        }
        let end = await clock.now
        return [
            "device": DeviceJSON.summary(id, device),
            "capability": .string(capability.stringValue),
            "requested_value": value,
            "confirmed_value": confirmed?.value ?? .null,
            "confirmed_by": confirmed.map { .string($0.by.rawValue) } ?? .null,
            "verified": .bool(confirmed.map { LooseValue.equal($0.value, written) } ?? false),
            "latency_ms": .number(max(0, end.timeIntervalSince(start) * 1000).rounded()),
        ]
    }

    /// The pre-write checks, in PRD §7.2 A2 / ADR 0025 §4 order; returns the hub's cached device and the
    /// capability written on it (the configured one, or what a legacy `custom(<UUID>)` became on it).
    private func check(_ value: JSONValue, on id: DeviceID, _ configured: Capability) async throws(ActionError)
        -> (Device, Capability)
    {
        guard let device = await hub.device(id) else {
            throw ActionError(code: Code.deviceNotFound, message: "Device not found: \(id)")
        }
        let capability = device.resolvedCapability(configured) ?? configured
        // A custom is written only through an alias with Writable on, and its value is checked against the alias's
        // kind (`CapabilityAlias.validate`); a treated standard capability passes both tables (ADR 0037 §3, §7).
        let alias = device.alias(for: capability)
        let isCustom = capability.isVendor
        guard isCustom ? alias?.writable == true : capability.isWritable else {
            throw ActionError(
                code: Code.capabilityNotWritable,
                message: "Capability \(capability.stringValue) is not writable"
            )
        }
        let valid = isCustom ? alias?.validate(value) == true
            : capability.validate(value) && (alias?.validate(value) ?? true)
        guard valid else {
            // The message names the capability, never the value (ADR 0022 §7).
            throw ActionError(code: Code.invalidValue, message: "The value is not valid for \(capability.stringValue)")
        }
        guard isCustom || capability.validateWrite(value, on: device.type) else {
            throw ActionError(code: Code.invalidValue, message: Self.notSettableMessage(capability, on: device.type))
        }
        guard device.capabilities.contains(capability) else {
            let error = DeviceError.unsupportedCapability(id, capability)
            throw ActionError(code: error.code, message: error.message)
        }
        guard device.canWrite(capability) else {
            throw ActionError(
                code: Code.capabilityNotWritable,
                message: "Capability \(capability.stringValue) is read only on this device"
            )
        }
        guard device.reachable else {
            throw ActionError(code: Code.deviceUnreachable, message: "Device \(id) is unreachable")
        }
        return (device, capability)
    }

    /// Why a word valid for the capability cannot be set on this device type (ADR 0034 §5). Names the capability
    /// and, for a Heater-Cooler's mode, the capability that turns it off; never the value (ADR 0022 §7).
    static func notSettableMessage(_ capability: Capability, on type: DeviceType) -> String {
        if capability == .thermostatMode, type == .heaterCooler {
            return "The value cannot be set for thermostat_mode on a heater-cooler: turn it off with on_off"
        }
        return "The value cannot be set for \(capability.stringValue): it is report-only"
    }

    /// The value confirmed by a `stateChanged` for `id`/`capability`, by the early read-back when it already
    /// matches `written`, or — at the deadline — by one final read (ADR 0025 §4, ADR 0026 §7). Throws
    /// `CancellationError` when the run is cancelled during the wait.
    private func confirmation(
        _ events: AsyncStream<DeviceEvent>,
        _ id: DeviceID,
        _ capability: Capability,
        written: JSONValue,
        start: Date
    ) async throws -> Confirmation {
        let early = await waitForConfirmation(events, id, capability, written: written, start: start)
        try Task.checkCancellation()
        if let early {
            return early
        }
        do {
            return try await Confirmation(value: hub.read(id, capability), by: .read)
        } catch let error as DeviceError {
            throw ActionError(code: error.code, message: error.message)
        }
    }

    /// Races the notification, the early read-back and the deadline; `nil` when neither confirmed in time.
    private func waitForConfirmation(
        _ events: AsyncStream<DeviceEvent>,
        _ id: DeviceID,
        _ capability: Capability,
        written: JSONValue,
        start: Date
    ) async -> Confirmation? {
        let clock = clock
        let deadline = start.addingTimeInterval(verifyTimeout)
        let readAt = readBackAfter < verifyTimeout ? start.addingTimeInterval(readBackAfter) : nil
        return await withTaskGroup(of: WaitStep.self) { group in
            group.addTask { await Self.notification(events, id, capability) }
            group.addTask {
                try? await clock.sleep(until: deadline)
                return .expired
            }
            if let readAt {
                group.addTask { await earlyRead(id, capability, written: written, at: readAt) }
            }
            defer { group.cancelAll() }
            while let step = await group.next() {
                switch step {
                case let .notified(value): return Confirmation(value: value, by: .notification)
                case let .readMatched(value): return Confirmation(value: value, by: .read)
                case .readInconclusive: continue
                case .expired: return nil
                }
            }
            return nil
        }
    }

    /// The first `stateChanged` for `id`/`capability`; `.expired` when the stream ends or the task is cancelled.
    private static func notification(
        _ events: AsyncStream<DeviceEvent>,
        _ id: DeviceID,
        _ capability: Capability
    ) async -> WaitStep {
        for await event in events {
            guard case let .stateChanged(device, changed, value, _, _) = event else { continue }
            if device == id, changed == capability {
                return .notified(value)
            }
        }
        return .expired
    }

    /// Sleeps until `instant`, then reads once: `.readMatched` when the value equals `written` (loosely).
    private func earlyRead(
        _ id: DeviceID,
        _ capability: Capability,
        written: JSONValue,
        at instant: Date
    ) async -> WaitStep {
        do {
            try await clock.sleep(until: instant)
            let value = try await hub.read(id, capability)
            return LooseValue.equal(value, written) ? .readMatched(value) : .readInconclusive
        } catch {
            return .readInconclusive
        }
    }

    /// The configured device ids, parsed; `invalid_config` for one that is not `backend:accessory:service`.
    private static func deviceIDs(_ config: DeviceActionConfig) throws(ActionError) -> [DeviceID] {
        try config.deviceIDs.map { raw throws(ActionError) in
            guard let id = DeviceID(rawValue: raw) else {
                throw ActionError(
                    code: ActionError.RunnerCode.invalidConfig,
                    message: "device_id is not a device id (backend:accessory:service)."
                )
            }
            return id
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
