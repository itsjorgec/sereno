import FlowEngine

/// The Device Abstraction Layer backend protocol, PRD §12 (with `write` returning the written value). A conforming type
/// integrates one
/// device ecosystem (HomeKit now; Home Assistant/Matter later — ADR 0007) behind the normalized
/// `Device`/`Capability` types.
///
/// `events` must support being requested more than once: each call returns a fresh `AsyncStream`
/// that receives every event emitted from that call onward (never a replay of history). Both
/// `HomeKitAdapter` and `SimulatedBackend` implement this contract; `DeviceHub` relies on it to
/// subscribe its own event pump independently of any other subscriber.
public protocol DeviceBackend: Sendable {
    /// Stable backend identifier, e.g. `"homekit"`, later `"home_assistant"`, `"matter"`.
    var id: String { get }
    func connect() async throws
    func devices() async throws -> [Device]
    func read(_ device: Device.ID, _ cap: Capability) async throws -> JSONValue
    /// Writes `value` and returns the value as written, in normalised form: the request after the backend's own
    /// snapping and clamping (ADR 0034 §6: `fan_speed` 50 on a 33.3 step is written as 66.6), so a confirmation
    /// can be compared with what the device was actually asked for. PRD §12 declares this requirement returning
    /// nothing; the return value was added by the 2026-11-07 review fix (finding 1).
    @discardableResult
    func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue
    /// State changes, reachability, and device added/removed.
    var events: AsyncStream<DeviceEvent> { get }
    /// The homes this backend groups its devices into (ADR 0041 §1), as of now; `deviceCount` may be 0 (the hub
    /// counts). Default: none, a backend without homes, whose devices have `home == nil`.
    func homes() async -> [HomeInfo]
    /// The full home list each time it changes (a home added, removed or renamed), with the same fresh-stream
    /// contract as `events`. Default: a stream that ends at once (the home list never changes).
    var homeUpdates: AsyncStream<[HomeInfo]> { get }
}

public extension DeviceBackend {
    func homes() async -> [HomeInfo] {
        []
    }

    var homeUpdates: AsyncStream<[HomeInfo]> {
        AsyncStream { $0.finish() }
    }
}
