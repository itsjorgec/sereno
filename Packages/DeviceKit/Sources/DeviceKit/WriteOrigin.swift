// WriteOrigin — who asked the hub for a write, for the flow-write guard (ADR 0040 §7).

import FlowEngine
import Foundation

/// Who asked ``DeviceHub`` for a write. A `.flow` write is remembered for a short window so the change it produces
/// can be told apart from a person's (`DeviceHub.attributedToFlow(_:)`); `.user` (the device page, every caller that
/// does not say) is not.
public enum WriteOrigin: Sendable, Hashable {
    /// A Flow's Device Action (`DeviceActionExecutor`).
    case flow
    /// Anything else: the device page, `DevicesModel`, tools.
    case user
}

/// A `.flow` write the hub has not yet matched to a change: the backend's as-written value and when it returned, on
/// the hub's clock. One slot per device and capability; a newer write replaces it.
struct RecentWrite: Sendable {
    let value: JSONValue
    let at: Date
}

/// The slot key: a device and the capability the backend writes and notifies (a treated alias's custom).
struct WriteKey: Hashable {
    let device: DeviceID
    let capability: Capability
}
