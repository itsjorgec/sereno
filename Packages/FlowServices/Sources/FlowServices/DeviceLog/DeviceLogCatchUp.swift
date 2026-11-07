// DeviceLogCatchUp — the recorder's launch catch-up: a value that changed while Sereno was not running gets one
// `state` row, so "Changed … ago" (D-85) dates the value the device has now, not the one it had before.

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

/// Which devices still need their first reading of this run compared with the log, and the comparison itself.
///
/// DeviceKit treats a device's first reading after a launch as a silent baseline (no `stateChanged`), so a light
/// switched at the wall overnight never produces a row. The recorder therefore compares, once per device and
/// run, each capability's current value with the newest logged `state` row for it:
///
/// - different: one `state` row, the current value, `previous` the logged value, observed now;
/// - the same, or no logged row at all: nothing (no row was written on first sight before either); a logged `0` /
///   `1` is the same as `false` / `true` (a row the ADR 0034 §7 rewrite moved keeps its raw HAP number);
/// - event-like capabilities (`button`) and unknown (`null`) values are never compared: a press is not a state;
/// - a row this run logged for the capability (a live change, even one still in the buffer) counts as the newest
///   logged row, so a live change that was logged is never logged twice, and one that was dropped (log off,
///   capability excluded) is not mistaken for logged;
/// - the hub's values can already hold a change whose event still waits in the recorder's queue (the catch-up
///   runs inside the `connected` event): the first live event after a catch-up row that carries the row's value
///   and is not later than it is that change, and is not logged a second time.
///
/// Only values the backend read or was notified of in this run are compared, never a cached one ("last value is
/// not accurate", owner, 2026-11-05). A device's values count as read when the recorder first sees it (the
/// start-time or post-connect device list, or its `deviceAdded`) while it is reachable: the backend read it at
/// enumeration. A device first seen unreachable is never compared: when it comes back HomeKit re-subscribes but
/// does not read, so what it holds is HomeKit's cache; its "Changed … ago" moves with its first live change.
/// A device with no value leaves the queue too: its first values arrive as live rows.
///
/// Turning the log on, or including an excluded capability again, compares every device again, once per such
/// change, because the rows of that time were dropped; only its fresh values count: all of them for a device read
/// at first sight and reachable since, else the capabilities notified since it last became reachable.
///
/// The rows are log rows only: they go through the recorder's buffer to the store, never to the hub, so no Device
/// Event trigger can see them.
struct DeviceLogCatchUp {
    /// Devices the recorder has seen in this run, reachable or not.
    private var sighted: Set<String> = []
    /// Devices whose every value was read in this run: reachable when first seen.
    private var read: Set<String> = []
    /// Devices to compare at the next flush.
    private var pending: Set<String> = []
    /// Devices compared since the launch or the last time the log started recording more.
    private var done: Set<String> = []
    /// Capabilities notified live since the device last became reachable (fresh even when the row was dropped).
    private var notified: [String: Set<String>] = [:]
    /// The newest `state` value this run logged per device and capability (buffered or written).
    private var logged: [String: [String: JSONValue]] = [:]
    /// Catch-up rows whose live event may still be queued: value and time per device and capability.
    private var caughtUp: [String: [String: (value: JSONValue, at: Date)]] = [:]

    var hasPending: Bool {
        !pending.isEmpty
    }

    /// The recorder sees `device` (a device list or a `deviceAdded`). The first sighting decides: reachable, its
    /// values were read at enumeration and it is queued; unreachable, it is never compared in this run.
    mutating func sight(_ device: String, reachable: Bool) {
        guard sighted.insert(device).inserted, reachable else { return }
        read.insert(device)
        pending.insert(device)
    }

    /// `device` went unreachable: what it holds from now on is a cache, so it is not compared any more.
    mutating func becameUnreachable(_ device: String) {
        read.remove(device)
        notified[device] = nil
        pending.remove(device)
    }

    /// A live `stateChanged` for `device` arrived: that capability's value is fresh, whether or not it is logged.
    /// Returns `false` when it is the change a catch-up row already logged (same value, not later than the row);
    /// any other event, including a later change, ends that check for the capability.
    mutating func noteLive(_ device: String, _ capability: String, value: JSONValue, at: Date) -> Bool {
        notified[device, default: []].insert(capability)
        guard let row = caughtUp[device]?[capability] else { return true }
        if at > row.at {
            caughtUp[device]?[capability] = nil
            return true
        }
        guard value == row.value else { return true }
        caughtUp[device]?[capability] = nil
        return false
    }

    /// `entry` went into the buffer: for a `state` row, the newest logged value of its capability.
    mutating func noteLogged(_ entry: DeviceLogEntry) {
        guard entry.kind == .state else { return }
        logged[entry.deviceID, default: [:]][entry.capability] = entry.value
    }

    /// `entries` left the buffer unwritten (the settings changed): they are not logged.
    mutating func forget(_ entries: [DeviceLogEntry]) {
        for entry in entries where entry.kind == .state && logged[entry.deviceID]?[entry.capability] == entry.value {
            logged[entry.deviceID]?[entry.capability] = nil
        }
    }

    /// The log now records more than before (it was turned on, or a capability was included again): every device
    /// with fresh values is compared again at the next flush, once.
    mutating func recompare() {
        done = []
        pending = read.union(notified.filter { !$0.value.isEmpty }.keys)
    }

    /// The queued devices, in order; they are no longer queued.
    mutating func take() -> [String] {
        defer { pending = [] }
        return pending.sorted()
    }

    /// Puts devices back in the queue (the log was off): the next flush tries again.
    mutating func requeue(_ devices: [String]) {
        for device in devices where !done.contains(device) {
            pending.insert(device)
        }
    }

    /// The catch-up rows of `device` against `stored` (its newest `state` rows in the store by capability, which
    /// this run's own logged rows override). Marks it compared; only fresh values are compared.
    mutating func entries(
        for device: Device,
        stored: [String: DeviceLogLatestState],
        recording: DeviceLogRecording,
        at now: Date
    ) -> [DeviceLogEntry] {
        let id = device.id.rawValue
        guard done.insert(id).inserted else { return [] }
        let wholeDevice = read.contains(id)
        let fresh = notified[id] ?? []
        var rows: [DeviceLogEntry] = []
        for (slug, value) in device.state.sorted(by: { $0.key < $1.key }) where wholeDevice || fresh.contains(slug) {
            guard let capability = Capability(string: slug), capability.valueKind != .event,
                  recording.records(capability), !value.isNull,
                  let last = logged[id]?[slug] ?? stored[slug]?.value, !Self.same(last, value) else { continue }
            rows.append(.state(device.id, capability, value, previous: last, at: now))
            caughtUp[id, default: [:]][slug] = (value, now)
        }
        return rows
    }

    /// Equal values, with a HAP `0` / `1` equal to `false` / `true`: a log row the ADR 0034 §7 rewrite moved from
    /// `custom(<UUID>)` to a boolean capability (a heater-cooler's Active, now `on_off`) keeps the raw number it
    /// was logged with, and that is not a change.
    static func same(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case let (.bool(flag), .number(number)), let (.number(number), .bool(flag)):
            number == (flag ? 1 : 0)
        default:
            lhs == rhs
        }
    }
}
