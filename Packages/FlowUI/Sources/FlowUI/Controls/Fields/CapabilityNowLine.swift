// CapabilityNowLine — the line under the Capability field (D-90, mockup 06 "Changed … ago" and "States"): "Now
// *value* · changed *when*" for the chosen device and capability. The second half shows only while the device event
// log records that capability; it is simply left out while the log is off, while its answer is pending and for a
// capability the log leaves out. An unreachable device reads "Last known *value*" with no "changed". Several devices
// give the spread ("Now 40% to 75% on 3 devices"), "Any device" the count and the spread ("On 12 devices now, from 38%
// to 61%"); both take the newest change across the devices (the batch `lastChanges(for:)`). No line while HomeKit is
// still connecting, before a capability is chosen, or when the device does not report it. One device's settable number
// rounds to its slider's display step when the device reports a step (D-115: 20.8 °C reads 69.5 °F, as "Set to" does).
// Pure, so `swift test` covers every state.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation

/// What the line follows: the stored device selection and the chosen capability.
public struct CapabilityNowKey: Sendable, Hashable {
    public var selection: [String]
    public var capability: Capability

    public init(selection: [String], capability: Capability) {
        self.selection = selection
        self.capability = capability
    }

    public var isAny: Bool {
        AnyDeviceChoice.isAny(selection)
    }

    /// Whether a state change of `capability` on `device` moves this line.
    public func follows(_ device: DeviceID, _ changed: Capability) -> Bool {
        changed == capability && (isAny || selection.contains(device.rawValue))
    }
}

/// The live values behind one line, as `InspectorData` publishes them: only what the line shows, so a reading that
/// repeats the shown value publishes nothing.
public struct CapabilityNowSnapshot: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        public var device: DeviceID
        public var value: JSONValue?
        public var reachable: Bool
        /// The device's own range for a capability it can be set to (D-115): one device's number rounds as its
        /// slider's does. `nil` for a reading, which keeps one decimal.
        public var range: CapabilityRange?

        public init(device: DeviceID, value: JSONValue?, reachable: Bool, range: CapabilityRange? = nil) {
            self.device = device
            self.value = value
            self.reachable = reachable
            self.range = range
        }
    }

    /// The covered devices that report the capability, by id.
    public var entries: [Entry]
    /// Changes seen live since the line started following, by device (newer than the log's answer).
    public var liveChangedAt: [DeviceID: Date]
    /// The Home has answered (``HomeAnswer``) or listed a device (HomeKit connects ~8 s after launch).
    public var isLoaded: Bool

    public init(entries: [Entry], liveChangedAt: [DeviceID: Date] = [:], isLoaded: Bool = true) {
        self.entries = entries
        self.liveChangedAt = liveChangedAt
        self.isLoaded = isLoaded
    }

    /// The snapshot of `key` over the Home's `devices`; `liveChangedAt` keyed by device for this capability.
    /// `homeAnswered` is the shared "has HomeKit answered" rule (``HomeAnswer``, as `InspectorData.isHomeLoaded`):
    /// an answered Home is loaded even when it has no devices; a non-empty list is loaded whatever the answer.
    public static func make(
        key: CapabilityNowKey, devices: [Device], liveChangedAt: [DeviceID: Date] = [:], homeAnswered: Bool = false
    ) -> CapabilityNowSnapshot {
        let covered: [Device] = if key.isAny {
            devices
        } else {
            key.selection.compactMap { id in devices.first { $0.id.rawValue == id } }
        }
        let entries = covered.filter { $0.capabilities.contains(key.capability) }
            .sorted { $0.id.rawValue < $1.id.rawValue }
            .map {
                Entry(
                    device: $0.id, value: $0.value(of: key.capability), reachable: $0.reachable,
                    range: $0.canWrite(key.capability) ? $0.range(of: key.capability) : nil
                )
            }
        let ids = Set(entries.map(\.device))
        return CapabilityNowSnapshot(
            entries: entries, liveChangedAt: liveChangedAt.filter { ids.contains($0.key) },
            isLoaded: homeAnswered || !devices.isEmpty
        )
    }
}

/// What the device event log answered for the line's devices.
public enum CapabilityNowLog: Sendable, Hashable {
    /// Asked, not answered yet: no "changed" part (the line does not wait for it).
    case pending
    /// The log is off or the runtime is stopped: no "changed" part.
    case off
    case loaded([DeviceID: DeviceLastChanges])
}

/// The line itself: emphasised parts in primary text, the rest secondary.
public struct CapabilityNowLine: Sendable, Hashable {
    public struct Part: Sendable, Hashable {
        public var text: String
        public var isEmphasised: Bool
    }

    public var parts: [Part]
    /// "changed 2 min ago", "no change recorded"; `nil` when the log does not answer for it.
    public var changed: String?

    /// The whole line as one string: VoiceOver and tests.
    public var text: String {
        let main = parts.map(\.text).joined(separator: " ")
        return changed.map { main + " \u{00B7} " + $0 } ?? main
    }

    static func plain(_ text: String) -> Part {
        Part(text: text, isEmphasised: false)
    }

    static func bold(_ text: String) -> Part {
        Part(text: text, isEmphasised: true)
    }

    // MARK: - Building

    /// The line for `key` from `snapshot` and the log's answer, `nil` when there is nothing to say.
    public static func make(
        key: CapabilityNowKey,
        snapshot: CapabilityNowSnapshot,
        log: CapabilityNowLog,
        now: Date
    ) -> CapabilityNowLine? {
        guard snapshot.isLoaded else { return nil }
        let capability = key.capability
        if key.isAny {
            return any(capability, snapshot: snapshot, log: log, now: now)
        }
        let entries = snapshot.entries
        switch entries.count {
        case 0:
            return nil
        case 1:
            let entry = entries[0]
            guard let value = entry.value, !value.isNull else {
                return CapabilityNowLine(parts: [plain("Reports nothing yet")], changed: nil)
            }
            let text = SliderScale.format(value, for: capability, range: entry.range)
            guard entry.reachable else {
                return CapabilityNowLine(parts: [plain("Last known"), bold(text)], changed: nil)
            }
            return CapabilityNowLine(
                parts: [plain("Now"), bold(text)],
                changed: changedText(capability, devices: [entry.device], snapshot: snapshot, log: log, now: now)
            )
        default:
            let reachable = entries.filter(\.reachable)
            let lead = reachable.isEmpty ? "Last known" : "Now"
            let values = entries.compactMap(\.value).filter { !$0.isNull }
            guard !values.isEmpty else {
                return CapabilityNowLine(parts: [plain("Reports nothing yet")], changed: nil)
            }
            var parts = [plain(lead)] + spread(values, capability)
            parts.append(plain("on \(entries.count) devices"))
            let changed = reachable.isEmpty ? nil : changedText(
                capability, devices: reachable.map(\.device), snapshot: snapshot, log: log, now: now
            )
            return CapabilityNowLine(parts: parts, changed: changed)
        }
    }

    /// "On 12 devices now, from 38% to 61%"; "No device reports Humidity now".
    private static func any(
        _ capability: Capability, snapshot: CapabilityNowSnapshot, log: CapabilityNowLog, now: Date
    ) -> CapabilityNowLine {
        let entries = snapshot.entries
        guard !entries.isEmpty else {
            return CapabilityNowLine(
                parts: [plain("No device reports \(DeviceLabels.name(of: capability)) now")], changed: nil
            )
        }
        var parts = [plain("On"), bold(DeviceListing.countText(entries.count)), plain("now")]
        let values = entries.compactMap(\.value).filter { !$0.isNull }
        if !values.isEmpty {
            parts[parts.count - 1] = plain("now,")
            let spread = spread(values, capability)
            if spread.count == 3 {
                parts += [plain("from")] + spread
            } else if Set(values.map { DeviceValueFormatter.format($0, for: capability) }).count == 1 {
                parts += [plain("all")] + spread
            } else {
                parts += spread
            }
        }
        let reachable = entries.filter(\.reachable).map(\.device)
        return CapabilityNowLine(
            parts: parts,
            changed: changedText(capability, devices: reachable, snapshot: snapshot, log: log, now: now)
        )
    }

    /// Numbers as low "to" high (one value when they agree); other values as counts, most first: "2 On, 1 Off".
    static func spread(_ values: [JSONValue], _ capability: Capability) -> [Part] {
        if case .number = capability.valueKind {
            let numbers = values.compactMap(\.doubleValue)
            if numbers.count == values.count, let low = numbers.min(), let high = numbers.max() {
                let lowText = DeviceValueFormatter.format(.number(low), for: capability)
                guard low != high else { return [bold(lowText)] }
                return [bold(lowText), plain("to"), bold(DeviceValueFormatter.format(.number(high), for: capability))]
            }
        }
        let counts = CapabilityListing.counts(values, capability)
        if counts.count == 1 {
            return [bold(counts[0].text)]
        }
        return [bold(counts.map { "\($0.count) \($0.text)" }.joined(separator: ", "))]
    }

    /// "changed 2 min ago" from the newest change across `devices` (the log's or one seen live); "no change
    /// recorded" when the log records the capability but holds none; `nil` while the log is off or pending, or
    /// leaves the capability out.
    static func changedText(
        _ capability: Capability, devices: [DeviceID], snapshot: CapabilityNowSnapshot, log: CapabilityNowLog,
        now: Date
    ) -> String? {
        guard case let .loaded(changes) = log, !devices.isEmpty else { return nil }
        var newest: Date?
        var recorded = false
        for device in devices {
            guard let lastChanges = changes[device] else { continue }
            switch lastChanges.lastChange(of: capability) {
            case .notRecorded:
                continue
            case .noChangeRecorded:
                recorded = true
            case let .changed(at):
                recorded = true
                newest = max(newest ?? at, at)
            }
            if let live = snapshot.liveChangedAt[device] {
                newest = max(newest ?? live, live)
            }
        }
        guard recorded else { return nil }
        guard let newest else { return "no change recorded" }
        return "changed " + DeviceValueFormatter.relative(newest, now: now)
    }
}
