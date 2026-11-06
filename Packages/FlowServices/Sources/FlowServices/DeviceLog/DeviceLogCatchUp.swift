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
/// A device is compared only while it is reachable and reports at least one value; otherwise it leaves the
/// queue (a reachable device's first values then arrive as live rows), and becoming reachable puts it back in
/// line. The rows are log rows only: they go through the
/// recorder's buffer to the store, never to the hub, so no Device Event trigger can see them.
struct DeviceLogCatchUp {
    /// Devices to compare at the next flush.
    private var pending: Set<String> = []
    /// Devices compared in this run.
    private var done: Set<String> = []
    /// Capabilities that had a live change in this run, for devices not compared yet.
    private var live: [String: Set<String>] = [:]

    var hasPending: Bool {
        !pending.isEmpty
    }

    /// Queues `device` for comparison unless it was compared in this run.
    mutating func consider(_ device: String) {
        if !done.contains(device) {
            pending.insert(device)
        }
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

    /// Puts devices back in the queue (the log was off, or the read failed): the next flush tries again.
    mutating func requeue(_ devices: [String]) {
        for device in devices {
            consider(device)
        }
    }

    /// The catch-up rows of `device` against `logged` (its newest `state` rows by capability), or `nil` when the
    /// device cannot be compared yet (unreachable, or no value reported). A non-`nil` result marks it compared.
    mutating func entries(
        for device: Device,
        logged: [String: DeviceLogLatestState],
        recording: DeviceLogRecording,
        at now: Date
    ) -> [DeviceLogEntry]? {
        let id = device.id.rawValue
        guard !done.contains(id) else { return [] }
        guard device.reachable, device.state.values.contains(where: { !$0.isNull }) else { return nil }
        done.insert(id)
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
