// DeviceLogLastChange — what the device page's "Changed … ago" (D-85) and the inspector's "Now value · changed
// when" (D-90) read: the recorder's current settings and the newest logged change per capability.

import DeviceKit
import Foundation

/// What the device event log records right now (the recorder's view of `device_log.enabled` and
/// `device_log.excluded_capabilities`). Exclusion is per capability across every device (ADR 0030 §4).
public struct DeviceLogRecording: Sendable, Hashable {
    public var enabled: Bool
    /// Capability slugs (`Capability.stringValue`) left out of the log.
    public var excluded: Set<String>

    public init(enabled: Bool, excluded: Set<String>) {
        self.enabled = enabled
        self.excluded = excluded
    }

    /// Whether `capability` is left out of the log, whether or not the log is on.
    public func isExcluded(_ capability: Capability) -> Bool {
        excluded.contains(capability.stringValue)
    }

    /// Whether a change of `capability` is being written to the log: the log is on and the capability is not
    /// excluded. The "changed …" text shows only while this is true.
    public func records(_ capability: Capability) -> Bool {
        enabled && !isExcluded(capability)
    }
}

/// The second line of a capability row (D-85) or the second half of the "Now" line (D-90).
public enum CapabilityLastChange: Sendable, Hashable {
    /// The log leaves this capability out: show no line and no placeholder.
    case notRecorded
    /// The log records it but holds no change of it (none since the log was turned on, or all pruned):
    /// "No change recorded".
    case noChangeRecorded
    /// The newest logged change: "Changed 2 min ago".
    case changed(at: Date)
}

/// The newest logged change of each capability of one device, while the log is on.
///
/// "Changed" is the newest `state` row of the device and capability. DeviceKit publishes a state change only
/// when the value differs from the last one it published (a launch's first reading is a baseline), and an
/// event-like capability (`button`) on every press, so each row is one change and every press counts.
/// Reachability and membership rows never count.
public struct DeviceLastChanges: Sendable, Hashable {
    public let deviceID: DeviceID
    /// Capability slug → time of its newest change; excluded capabilities are not in it.
    public let changedAt: [String: Date]
    /// The capabilities the log leaves out, at the time of the read.
    public let excluded: Set<String>

    public init(deviceID: DeviceID, changedAt: [String: Date], excluded: Set<String>) {
        self.deviceID = deviceID
        self.changedAt = changedAt.filter { !excluded.contains($0.key) }
        self.excluded = excluded
    }

    /// What to show for `capability` of this device.
    public func lastChange(of capability: Capability) -> CapabilityLastChange {
        let slug = capability.stringValue
        if excluded.contains(slug) {
            return .notRecorded
        }
        return changedAt[slug].map { .changed(at: $0) } ?? .noChangeRecorded
    }
}
