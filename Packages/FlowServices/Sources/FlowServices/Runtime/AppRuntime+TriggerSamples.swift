// AppRuntime+TriggerSamples — the live sample a test uses when a trigger has no recorded run (D-45).

import DeviceKit
import FlowEngine
import Foundation

extension AppRuntime {
    /// The sample of what reaches `action` when no run recorded it, or `nil` when none can be built (then the
    /// caller falls back to the declared shape). A trigger gets its own sample; any other action gets its first
    /// predecessor's when that is a trigger or a Device Action in `get` mode (ADR 0033 §5,
    /// `AppRuntime+DeviceReadSample`), or the Flow's first trigger's when it has no predecessor.
    func liveSampleInput(for action: Action, in flow: Flow, system: RuntimeSystem) async -> JSONValue? {
        let source: Action? = if action.isTrigger {
            action
        } else if let edge = flow.graph.incomingEdges(to: action.slug).first {
            flow.action(edge.from)
        } else {
            flow.actions.first(where: \.isTrigger)
        }
        guard let source else { return nil }
        let now = await clock.now
        let sample: JSONValue? = switch source.type {
        case .deviceEvent: await deviceEventSample(source.config, home: flow.homeID, hub: system.hub, now: now)
        case .schedule: await scheduleSample(source, in: flow, system: system, now: now)
        case .webhook: Self.webhookSample(source.config, now: now)
        case .deviceAction: await deviceReadSample(source.config, home: flow.homeID, hub: system.hub, now: now)
        default: nil
        }
        guard case var .object(members)? = sample else { return nil }
        members["live_sample"] = .bool(true)
        return .object(members)
    }

    /// The keys `DeviceEventSource` emits, from the device's current value; `previous_value` is `null`; with
    /// `held_for`,
    /// also `held_since` (as `changed_at`) and `held_for_seconds`. For
    /// `device_id: "any"` the device is the first (by name) in the Flow's home that reports the capability (ADR 0032
    /// §2, ADR 0041 §4). The device object is `DeviceJSON.summary` (with `home`), as the trigger emits it.
    private func deviceEventSample(
        _ config: [String: JSONValue], home: HomeID?, hub: DeviceHub, now: Date
    ) async -> JSONValue? {
        let rawID = config["device_id"]?.stringValue ?? config["device_ids"]?.arrayValue?.first?.stringValue
        guard let rawID, let capabilityName = config["capability"]?.stringValue,
              let capability = Capability(string: capabilityName)
        else { return nil }
        let device: Device? = if rawID == DeviceEventConfig.anyDevice {
            await hub.devices(in: home).filter { $0.capabilities.contains(capability) }
                .min { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
        } else if let id = DeviceID(rawValue: rawID) {
            await hub.device(id)
        } else {
            nil
        }
        guard let device else { return nil }
        let id = device.id
        let value = device.value(of: capability) ?? .null
        let changedAt = JSONValue.string(now.formatted(Date.ISO8601FormatStyle()))
        var sample: [String: JSONValue] = [
            "device": DeviceJSON.summary(id, device),
            "capability": .string(capability.stringValue),
            "capability_name": .string(capability.displayName),
            "value": value,
            "value_text": .string(CapabilityValueFormatter.text(value, for: capability)),
            "previous_value": .null,
            "previous_value_text": .string(CapabilityValueFormatter.placeholder),
            "changed_at": changedAt,
        ]
        // A held trigger also carries the hold (ADR 0025 §3, notes 2026-11-16); an invalid `held_for` adds nothing.
        if let held = config["held_for"].flatMap({ try? DurationLiteral($0) }) {
            sample["held_since"] = changedAt
            sample["held_for_seconds"] = .number(held.seconds)
        }
        return .object(sample)
    }

    /// The keys the Scheduler emits (`scheduled_for`, `fired_at`, `mode`), with the next occurrence computed by a
    /// throwaway Scheduler over the stored location, so the live one is never touched. `nil` when the config is
    /// invalid or nothing is in reach.
    private func scheduleSample(_ action: Action, in flow: Flow, system: RuntimeSystem, now: Date) async -> JSONValue? {
        let location = HomeLocationProvider(database: system.database, home: flow.homeID)
        let scheduler = Scheduler(clock: clock, location: location) { _ in }
        do {
            try await scheduler.register(
                flowID: flow.id, actionID: action.id, slug: action.slug, config: action.config, enabledAt: now
            )
        } catch {
            return nil
        }
        guard let next = await scheduler.nextOccurrence(for: action.id) else { return nil }
        let zone = ScheduleConfig(config: action.config)?.timeZone ?? .current
        let style = Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: zone)
        let text = JSONValue.string(next.formatted(style))
        return [
            "scheduled_for": text,
            "fired_at": text,
            "mode": .string(action.config["mode"]?.stringValue ?? ScheduleConfig.Mode.dailyAt.rawValue),
        ]
    }

    /// The keys the webhook listener emits for a request to the configured path.
    private static func webhookSample(_ config: [String: JSONValue], now: Date) -> JSONValue? {
        guard let path = config["path"]?.stringValue, !path.isEmpty else { return nil }
        return [
            "method": "POST",
            "path": .string("/hooks/" + path),
            "headers": ["content-type": "application/json"],
            "query": [:],
            "body": ["example": true],
            "received_at": .string(now.formatted(Date.ISO8601FormatStyle(timeZone: .gmt))),
        ]
    }
}
