// DeviceActionExecutor+Get — A2 Device Action `mode: "get"` (ADR 0033 §2–§3, with the owner's failure policy of
// 2026-11-05: the config's shape decides, and the last known value is never substituted).

import FlowEngine
import Foundation

/// `get` reads the capability live through `DeviceHub.read`, on every target at once, each read bounded by
/// `readTimeout` on the injected clock; it never writes.
///
/// - Configuration errors fail the action in both forms, before any read: `device_not_found`,
///   `unsupported_capability` (the device does not report the capability), `invalid_config`.
/// - A read that answers `null` (a device that never reported the value, a capability with nothing to read) is a
///   failed reading with `no_value` (``readingOutcome(_:)``): a reading is a value, or `null` with an error.
/// - **Single form** (`device_id` naming one device): emits the reading. A read that throws fails the action with
///   the backend's `DeviceError` code (`device_unreachable`, `backend_unavailable`, …), one with no value with
///   `no_value`, one that does not answer in time with `timeout` (the runner's code); the runner applies
///   `on_error` as for a failed `set`.
/// - **List form** (`device_ids[]` of any length, or `device_id: "any"`): emits
///   `{ capability, capability_name, readings, count, failed_count, observed_at }` and never fails because a device
///   did not answer: that reading has `value: null`, `value_text: null` and `error: { code, message }`. `"any"`
///   reads every device that reports the capability, by name, in the Flow's home (ADR 0041 §4; every home for a Flow
///   without one); none is `readings: []`.
///
/// A reading is `{ device, capability, capability_name, value, value_text, previous_value, observed_at, error }`,
/// the Device Event trigger's event (PRD §7.1 T1) with the read instant and the error. `previous_value` is the
/// hub's last known value before the read (falling back to the cached device state), kept on a failed reading.
extension DeviceActionExecutor {
    /// A device the `get` reads, with the hub's cached copy and the capability read on it (the configured one, or
    /// what a legacy `custom(<UUID>)` became on it, ADR 0034 §7).
    struct ReadTarget: Sendable {
        let id: DeviceID
        let device: Device
        let capability: Capability
    }

    /// What one bounded read ended with.
    enum ReadOutcome: Sendable {
        case value(JSONValue)
        case failed(ActionError)
        /// The run was cancelled while waiting.
        case cancelled
    }

    /// One finished reading.
    struct Reading: Sendable {
        let target: ReadTarget
        let previous: JSONValue?
        let outcome: Result<JSONValue, ActionError>
        let observedAt: Date
    }

    func get(_ config: DeviceActionConfig, _ capability: Capability, _ ids: [DeviceID], home: HomeID? = nil)
        async throws -> ExecutionResult
    {
        try Task.checkCancellation()
        let targets = try await readTargets(config, capability, ids, home: home)
        let readings = try await readAll(targets)
        guard config.isListForm else {
            // The single form names exactly one device, so there is exactly one reading.
            guard let reading = readings.first else {
                throw ActionError(code: ActionError.RunnerCode.invalidConfig, message: "device_id is required.")
            }
            if case let .failure(error) = reading.outcome {
                throw error
            }
            return ExecutionResult(output: Self.json(reading))
        }
        let observedAt = await clock.now
        let failed = readings.count(where: {
            if case .failure = $0.outcome {
                true
            } else {
                false
            }
        })
        let listCapability = targets.first?.capability ?? Capability.resolvingLegacy(capability, on: nil) ?? capability
        return ExecutionResult(output: Self.readingsJSON(
            listCapability,
            devices: targets.map(\.device),
            readings: readings.map(Self.json),
            failedCount: failed,
            observedAt: observedAt
        ))
    }

    // MARK: - Targets

    /// The devices to read, in config order (`"any"`: every device of `home` reporting `capability`, by name, then
    /// id; every device when `home` is `nil`). A legacy `custom(<UUID>)` is read as the capability it became on each
    /// device (`Device.resolvedCapability`).
    private func readTargets(
        _ config: DeviceActionConfig, _ capability: Capability, _ ids: [DeviceID], home: HomeID?
    ) async throws(ActionError) -> [ReadTarget] {
        if config.isAnyDevice {
            return await hub.devices(in: home)
                .sorted { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
                .compactMap { device in
                    device.resolvedCapability(capability)
                        .map { ReadTarget(id: device.id, device: device, capability: $0) }
                }
        }
        var targets: [ReadTarget] = []
        for id in ids {
            guard let device = await hub.device(id) else {
                throw ActionError(code: Code.deviceNotFound, message: "Device not found: \(id)")
            }
            guard let resolved = device.resolvedCapability(capability) else {
                let error = DeviceError.unsupportedCapability(id, capability)
                throw ActionError(code: error.code, message: error.message)
            }
            targets.append(ReadTarget(id: id, device: device, capability: resolved))
        }
        return targets
    }

    // MARK: - Reads

    /// Reads every target concurrently; throws `CancellationError` when the run is cancelled meanwhile.
    private func readAll(_ targets: [ReadTarget]) async throws -> [Reading] {
        let readings = await withTaskGroup(of: (Int, Reading?).self) { group in
            for (index, target) in targets.enumerated() {
                group.addTask { await (index, read(target)) }
            }
            var ordered = [Reading?](repeating: nil, count: targets.count)
            for await (index, reading) in group {
                ordered[index] = reading
            }
            return ordered
        }
        try Task.checkCancellation()
        // `nil` only for a read that ended `.cancelled`, which the run's cancellation explains.
        guard readings.allSatisfy({ $0 != nil }) else { throw CancellationError() }
        return readings.compactMap(\.self)
    }

    /// One target's reading; `nil` when the run was cancelled during the read.
    private func read(_ target: ReadTarget) async -> Reading? {
        let capability = target.capability
        let previous = await hub.lastKnownValue(target.id, capability) ?? target.device.value(of: capability)
        let outcome: Result<JSONValue, ActionError>
        switch await boundedRead(target.id, capability) {
        case let .value(value): outcome = Self.readingOutcome(value)
        case let .failed(error): outcome = .failure(error)
        case .cancelled: return nil
        }
        return await Reading(target: target, previous: previous, outcome: outcome, observedAt: clock.now)
    }

    /// `hub.read` raced against `readTimeout` on the injected clock. The read runs in its own task, so a read that
    /// never returns cannot hold the action: at the deadline the executor stops waiting, cancels that task and
    /// returns `timeout`; a backend that ignores cancellation finishes the read later and its result is
    /// dropped (the hub still records the value as last known). The timer task always ends: by its deadline, or
    /// cancelled once the race is decided or the run is cancelled.
    func boundedRead(_ id: DeviceID, _ capability: Capability) async -> ReadOutcome {
        let race = ReadRace()
        let hub = hub
        let clock = clock
        let deadline = await clock.now.addingTimeInterval(readTimeout)
        let timeoutError = ActionError(
            code: ActionError.RunnerCode.timeout,
            message: "Device \(id) did not answer within \(readTimeout.formatted()) s"
        )
        let read = Task {
            await race.offer(Self.outcome { try await hub.read(id, capability) })
        }
        let timer = Task {
            do {
                try await clock.sleep(until: deadline)
                await race.offer(.failed(timeoutError))
            } catch {
                await race.offer(.cancelled)
            }
        }
        let outcome = await withTaskCancellationHandler {
            await race.wait()
        } onCancel: {
            timer.cancel()
        }
        timer.cancel()
        read.cancel()
        return outcome
    }

    /// Maps a read's result: a `DeviceError` keeps its code, as a failed `set` does.
    private static func outcome(_ read: () async throws -> JSONValue) async -> ReadOutcome {
        do {
            return try await .value(read())
        } catch let error as DeviceError {
            return .failed(ActionError(code: error.code, message: error.message))
        } catch let error as ActionError {
            return .failed(error)
        } catch is CancellationError {
            // Only the timer reports the run's cancellation; a read cancelled by its backend is a failed read.
            return .failed(ActionError(code: ActionError.RunnerCode.cancelled, message: "The read was cancelled."))
        } catch {
            return .failed(ActionError(code: ActionError.RunnerCode.executorFailed, message: "The read failed."))
        }
    }

    /// One reading as JSON (ADR 0033 §3): the trigger's `device`, `capability`, `capability_name`, `value`,
    /// `value_text` and `previous_value` (PRD §7.1 T1), plus `observed_at` and `error` (`null` on success). A failed
    /// reading's `value` and `value_text` are `null`; nothing stands in for them.
    private static func json(_ reading: Reading) -> JSONValue {
        readingJSON(
            reading.target.device, reading.target.capability, outcome: reading.outcome, previous: reading.previous,
            observedAt: reading.observedAt
        )
    }
}

// MARK: - Shared JSON

public extension DeviceActionExecutor {
    /// What a read's value means for a reading (ADR 0033 §2, owner 2026-11-05: a reading is a value, or `null` with
    /// an error): a value is a success; `null` (a device that never reported one, a capability with nothing to
    /// read) is the failure `no_value`. Public so the inspector's live sample applies the same rule.
    static func readingOutcome(_ value: JSONValue) -> Result<JSONValue, ActionError> {
        guard value.isNull else { return .success(value) }
        return .failure(ActionError(code: Code.noValue, message: "The device has no value for this capability."))
    }

    /// One reading's JSON (ADR 0033 §3), the keys a `get` emits: `device`, `capability`, `capability_name`, `value`,
    /// `value_text`, `previous_value`, `observed_at` and `error`. A successful `outcome` gives its value (`value_text`
    /// `null` when the value is) and `error: null`; a failed one `value` and `value_text` `null` and
    /// `error: { code, message }`. Public so the inspector's live sample (FlowServices) builds exactly what the
    /// executor emits.
    static func readingJSON(
        _ device: Device,
        _ capability: Capability,
        outcome: Result<JSONValue, ActionError>,
        previous: JSONValue?,
        observedAt: Date
    ) -> JSONValue {
        let value = (try? outcome.get()) ?? .null
        let error: JSONValue = switch outcome {
        case .success: .null
        case let .failure(failure): ["code": .string(failure.code), "message": .string(failure.message)]
        }
        return [
            "device": DeviceJSON.summary(device.id, device),
            "capability": .string(capability.stringValue),
            "capability_name": .string(device.displayName(of: capability)),
            "value": value,
            "value_text": value.isNull ? .null : .string(CapabilityValueFormatter.text(value, for: capability)),
            "previous_value": previous ?? .null,
            "observed_at": .string(DeviceJSON.iso(observedAt)),
            "error": error,
        ]
    }

    /// The list form's event (ADR 0033 §3): `{ capability, capability_name, readings, count, failed_count,
    /// observed_at }`. `capability_name` is the first device's name for the capability, else the generic one.
    static func readingsJSON(
        _ capability: Capability,
        devices: [Device],
        readings: [JSONValue],
        failedCount: Int,
        observedAt: Date
    ) -> JSONValue {
        let name = devices.first?.displayName(of: capability) ?? capability.displayName
        return [
            "capability": .string(capability.stringValue),
            "capability_name": .string(name),
            "readings": .array(readings),
            "count": .number(Double(readings.count)),
            "failed_count": .number(Double(failedCount)),
            "observed_at": .string(DeviceJSON.iso(observedAt)),
        ]
    }
}

/// The first outcome of a read and its timer; later offers are ignored.
private actor ReadRace {
    private var outcome: DeviceActionExecutor.ReadOutcome?
    private var waiter: CheckedContinuation<DeviceActionExecutor.ReadOutcome, Never>?

    func offer(_ value: DeviceActionExecutor.ReadOutcome) {
        guard outcome == nil else { return }
        outcome = value
        waiter?.resume(returning: value)
        waiter = nil
    }

    func wait() async -> DeviceActionExecutor.ReadOutcome {
        if let outcome {
            return outcome
        }
        return await withCheckedContinuation { waiter = $0 }
    }
}
