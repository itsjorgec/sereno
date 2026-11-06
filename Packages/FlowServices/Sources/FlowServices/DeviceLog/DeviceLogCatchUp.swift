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
/// - the same, or no logged row at all: nothing (no row was written on first sight before either);
/// - event-like capabilities (`button`) and unknown (`null`) values are never compared: a press is not a state;
/// - a capability that already had a live `stateChanged` in this run is skipped: that row is newer and exact.
///
/// Only values the backend read or was notified of in this run are compared, never a cached one ("last value is
/// not accurate", owner, 2026-11-05). A device's values count as read when the recorder first sees it (the
/// start-time or post-connect device list, or its `deviceAdded`) while it is reachable: the backend read it at
/// enumeration. A device first seen unreachable is never compared: when it comes back HomeKit re-subscribes but
/// does not read, so what it holds is HomeKit's cache; its "Changed … ago" moves with its first live change.
/// A device with no value leaves the queue too: its first values arrive as live rows. The rows are log rows
/// only: they go through the recorder's buffer to the store, never to the hub, so no Device Event trigger can see
/// them.
struct DeviceLogCatchUp {
    /// Devices the recorder has seen in this run, reachable or not.
    private var sighted: Set<String> = []
    /// Devices whose every value was read in this run: reachable when first seen.
    private var read: Set<String> = []
    /// Devices to compare at the next flush.
    private var pending: Set<String> = []
    /// Devices compared in this run.
    private var done: Set<String> = []
    /// Capabilities that had a live change in this run, for devices not compared yet.
    private var live: [String: Set<String>] = [:]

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
        pending.remove(device)
    }

    /// A live `stateChanged` was recorded for `device`; its capability no longer needs a catch-up.
    mutating func noteLive(_ device: String, _ capability: String) {
        if !done.contains(device) {
            live[device, default: []].insert(capability)
        }
    }

    /// The queued devices, in order; they are no longer queued.
    mutating func take() -> [String] {
        defer { pending = [] }
        return pending.sorted()
    }

    /// Puts devices back in the queue (the log was off): the next flush tries again.
    mutating func requeue(_ devices: [String]) {
        for device in devices where read.contains(device) && !done.contains(device) {
            pending.insert(device)
        }
    }

    /// The catch-up rows of `device` against `logged` (its newest `state` rows by capability). Marks it compared;
    /// a device whose values were not read in this run gives none.
    mutating func entries(
        for device: Device,
        logged: [String: DeviceLogLatestState],
        recording: DeviceLogRecording,
        at now: Date
    ) -> [DeviceLogEntry] {
        let id = device.id.rawValue
        guard done.insert(id).inserted, read.contains(id) else { return [] }
        let skipped = live.removeValue(forKey: id) ?? []
        var rows: [DeviceLogEntry] = []
        for (slug, value) in device.state.sorted(by: { $0.key < $1.key }) {
            guard let capability = Capability(string: slug), capability.valueKind != .event,
                  recording.records(capability), !value.isNull, !skipped.contains(slug),
                  let last = logged[slug], last.value != value else { continue }
            rows.append(.state(device.id, capability, value, previous: last.value, at: now))
        }
        return rows
    }
}
