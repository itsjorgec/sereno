// DeviceLogMapping — `DeviceEvent` and `Device` onto the plain FlowStore rows of the device log (ADR 0030 §1, §3),
// and the store seam the recorder writes through.

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

/// Where ``DeviceEventRecorder`` writes: ``DeviceLogRepository`` in the app, a failing twin in tests.
public protocol DeviceLogSink: Sendable {
    /// One transaction per call.
    func append(_ entries: [DeviceLogEntry]) async throws
    func upsertDevices(_ rows: [DeviceCacheRow]) async throws
    @discardableResult
    func markRemoved(_ id: String, at date: Date) async throws -> Bool
    @discardableResult
    func setReachable(_ id: String, reachable: Bool, at date: Date) async throws -> Bool
    func devices(includingRemoved: Bool) async throws -> [DeviceCacheRow]
    /// The newest `state` row's value and time per capability of each device, in one read (the launch catch-up).
    func latestStates(deviceIDs: [String]) async throws -> [String: [String: DeviceLogLatestState]]
}

extension DeviceLogRepository: DeviceLogSink {}

/// The capability names the log uses for rows that are not a `stateChanged` (ADR 0030 §1).
public enum DeviceLogCapability {
    /// `reachability` rows; value `true`/`false`.
    public static let reachable = "reachable"
    /// `added` and `removed` rows; value is the device name snapshot (or its id when no name is known).
    public static let device = "device"
}

extension DeviceCacheRow {
    /// The cache row for a hub device: capabilities as a JSON array of capability slugs, and the backend's own
    /// names for them (D-71), so a removed device's characteristics still read by name. The capabilities are the
    /// device's own: a standard capability a treated alias added (`Device.aliasedCapabilities`, ADR 0037 §7) is left
    /// out, so the cache keeps what the backend reports and never depends on the owner's alias table. `home_id` is
    /// the device's home (ADR 0041 §1), `nil` for a backend without homes (the store then keeps the stored one).
    init(_ device: Device) {
        let own = device.capabilities.filter { device.aliasedCapabilities[$0] == nil }
        self.init(
            id: device.id.rawValue,
            backend: device.backend,
            name: device.name,
            room: device.room,
            type: device.type.rawValue,
            capabilities: .array(own.map { .string($0.stringValue) }),
            capabilityNames: device.capabilityNames,
            lastSeen: device.lastSeen,
            reachable: device.reachable,
            homeID: device.home?.id
        )
    }
}

extension DeviceLogEntry {
    /// A `stateChanged` row, `previous` as the event carries it.
    static func state(
        _ device: DeviceID, _ capability: Capability, _ value: JSONValue, previous: JSONValue?, at date: Date
    ) -> DeviceLogEntry {
        DeviceLogEntry(
            deviceID: device.rawValue, capability: capability.stringValue, value: value, previous: previous,
            kind: .state, observedAt: date
        )
    }

    /// A `reachabilityChanged` row.
    static func reachability(_ device: DeviceID, _ reachable: Bool, at date: Date) -> DeviceLogEntry {
        DeviceLogEntry(
            deviceID: device.rawValue, capability: DeviceLogCapability.reachable, value: .bool(reachable),
            kind: .reachability, observedAt: date
        )
    }

    /// An `added` or `removed` row carrying the name snapshot.
    static func membership(_ kind: Kind, _ device: String, name: String, at date: Date) -> DeviceLogEntry {
        DeviceLogEntry(
            deviceID: device, capability: DeviceLogCapability.device, value: .string(name), kind: kind,
            observedAt: date
        )
    }
}
