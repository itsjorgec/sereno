// DeviceTriggerFire and DeviceTriggerError — what DeviceEventSource hands out and what it rejects
// (PRD §7.1 T1, ADR 0025 §3).

import FlowEngine
import Foundation

/// One firing of a Device Event trigger, handed to the source's handler, which the app wires to
/// `RunCoordinator.start` (ADR 0023 §5, ADR 0025 §3).
public struct DeviceTriggerFire: Sendable, Hashable {
    public var flowID: FlowID
    public var actionID: ActionID
    public var slug: Slug
    /// `{ "device": { id, name, home, room, type }, "capability", "capability_name", "value", "value_text",
    /// "previous_value", "previous_value_text", "changed_at" }` (PRD §7.1 T1 "Emits"; D-44). The `_name` and
    /// `_text` keys are ``Capability/displayName`` and ``CapabilityValueFormatter/text(_:for:)`` — "On / off",
    /// "On", "Off"; `previous_value_text` is "—" when there is no previous value.
    public var event: JSONValue

    public init(flowID: FlowID, actionID: ActionID, slug: Slug, event: JSONValue) {
        self.flowID = flowID
        self.actionID = actionID
        self.slug = slug
        self.event = event
    }
}

/// A Device Event config the source cannot register; the issues surface as `invalid_config`, like
/// `ScheduleError` (ADR 0024, ADR 0025 §3).
public struct DeviceTriggerError: Error, Sendable, Hashable {
    public var issues: [ConfigIssue]

    public init(issues: [ConfigIssue]) {
        self.issues = issues
    }
}

/// JSON shapes shared by the trigger's event and the Device Action's output (PRD §7.1 T1, §7.2 A2). Public so
/// FlowServices' trigger samples build the same `device` object.
public enum DeviceJSON {
    /// `{ id, name, home, room, type }` from the hub's cached device; `name`/`home`/`room`/`type` are `null` when
    /// the hub no longer knows the device, and `home` (the home's name, ADR 0041 §5) is `null` for a device without
    /// one.
    public static func summary(_ id: DeviceID, _ device: Device?) -> JSONValue {
        [
            "id": .string(id.rawValue),
            "name": device.map { .string($0.name) } ?? .null,
            "home": device?.home.map { .string($0.name) } ?? .null,
            "room": device?.room.map { .string($0) } ?? .null,
            "type": device.map { .string($0.type.rawValue) } ?? .null,
        ]
    }

    /// ISO-8601 in UTC without fractional seconds (`2026-09-30T18:30:00Z`), matching the runner's timestamps.
    public static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle())
    }
}
