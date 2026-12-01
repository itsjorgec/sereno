// AppRuntime+DeviceReadSample — the live sample of a Device Action in `get` mode (ADR 0033 §5, D-45).

import DeviceKit
import FlowEngine
import Foundation

extension AppRuntime {
    /// What a `get` with `config` would emit, built from the values the hub already holds: it never reads a
    /// device. The keys are the executor's (`DeviceActionExecutor.readingJSON` / `readingsJSON`), so the sample has
    /// the reading of ADR 0033 §3 with `error: null`, or the list form's `{ readings, count, failed_count, … }`,
    /// by `DeviceActionConfig.isListForm`; `"any"` is every device of the Flow's home `home` reporting the capability,
    /// by name (ADR 0041 §4; `nil`: every device).
    ///
    /// - A device with no known value yet: what a read would give, `value: null` with `error: no_value`
    ///   (``DeviceActionExecutor/readingOutcome(_:)``) in the list form; in the single form the action would fail,
    ///   so there is no sample (`nil`).
    /// - An unreachable device: in the list form its reading is `value: null` with `error: device_unreachable`,
    ///   what a read would give; in the single form the action would fail, so there is no sample (`nil`).
    /// - `previous_value` is `null`: there is no read, so no value before it (as the trigger's sample does).
    ///
    /// `nil` (the caller falls back to the declared shape) for a `set` config, an invalid one, an unknown device or
    /// one without the capability, as the executor fails those before any read.
    func deviceReadSample(
        _ config: [String: JSONValue], home: HomeID? = nil, hub: DeviceHub, now: Date
    ) async -> JSONValue? {
        guard let decoded = DeviceActionConfig(config: config), decoded.mode == .get,
              let capability = Capability(string: decoded.capability)
        else { return nil }
        var devices: [Device] = []
        if decoded.isAnyDevice {
            devices = await hub.devices(in: home)
                .filter { $0.capabilities.contains(capability) }
                .sorted { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
        } else {
            for raw in decoded.deviceIDs {
                guard let id = DeviceID(rawValue: raw), let device = await hub.device(id),
                      device.capabilities.contains(capability)
                else { return nil }
                devices.append(device)
            }
        }
        var readings: [JSONValue] = []
        var failed = 0
        for device in devices {
            let outcome: Result<JSONValue, ActionError>
            if device.reachable {
                let held = await hub.lastKnownValue(device.id, capability) ?? device.value(of: capability)
                outcome = DeviceActionExecutor.readingOutcome(held ?? .null)
            } else {
                let unreachable = DeviceError.unreachable(device.id)
                outcome = .failure(ActionError(code: unreachable.code, message: unreachable.message))
            }
            if case .failure = outcome {
                failed += 1
            }
            readings.append(DeviceActionExecutor.readingJSON(
                device, capability, outcome: outcome, previous: nil, observedAt: now
            ))
        }
        guard decoded.isListForm else {
            guard failed == 0, let reading = readings.first else { return nil }
            return reading
        }
        return DeviceActionExecutor.readingsJSON(
            capability, devices: devices, readings: readings, failedCount: failed, observedAt: now
        )
    }
}
