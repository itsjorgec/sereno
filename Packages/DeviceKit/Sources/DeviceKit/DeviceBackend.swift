import FlowEngine

/// The Device Abstraction Layer backend protocol, PRD §12 verbatim. A conforming type integrates one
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
    func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws
    /// State changes, reachability, and device added/removed.
    var events: AsyncStream<DeviceEvent> { get }
}
