import FlowEngine
import Foundation

/// An event published on `DeviceBackend.events` / `DeviceHub.events()`: "state changes,
/// reachability, device added/removed" (PRD §12), plus a backend's own connection-state transitions.
public enum DeviceEvent: Sendable, Hashable {
    /// A capability's value changed. `previous` is the prior known value, when there was one (PRD
    /// §7.1 T1 emits `previous_value`; §7.2 A2 write-then-verify relies on this to compute it).
    case stateChanged(device: DeviceID, capability: Capability, value: JSONValue, previous: JSONValue?, at: Date)
    /// A device became reachable or unreachable (PRD §12 "per-device reachability tracking").
    case reachabilityChanged(device: DeviceID, reachable: Bool, at: Date)
    /// A new device appeared (e.g. a HomeKit accessory paired in Apple Home; PRD §3 C3).
    case deviceAdded(Device)
    /// A previously-known device disappeared.
    case deviceRemoved(DeviceID)
    /// A backend's own connection state changed (PRD §12 reliability requirements).
    case backendStateChanged(backend: String, state: BackendState)
}
