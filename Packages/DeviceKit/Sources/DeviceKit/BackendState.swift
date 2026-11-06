// BackendState — a `DeviceBackend`'s connection state (PRD §12 reliability requirements: "automatic
// re-subscription after `HMHomeManager` reloads; exponential-backoff reconnect"; DESIGN.md §10
// "HomeKit health" pill: "Connected · N devices", "Reconnecting…", "Not authorized").

/// The connection state of a registered `DeviceBackend`, as surfaced by `DeviceHub.backendState(_:)`
/// and (eventually) the Settings › HomeKit health panel (PRD §12, DESIGN.md §10).
public enum BackendState: Sendable, Hashable, Codable {
    case disconnected
    case connecting
    case connected
    case reconnecting
    case notAuthorized
}

public extension DeviceError {
    /// The `backendUnavailable` reason a backend's `connect()` throws when access is refused
    /// (`HomeKitSession.connectionError`; `DeviceError` has no case of its own for it).
    static let notAuthorizedReason = "not_authorized"

    /// Whether this is the refused-access error, which `DeviceHub` records as `BackendState.notAuthorized`.
    var isNotAuthorized: Bool {
        if case let .backendUnavailable(_, reason) = self {
            return reason == Self.notAuthorizedReason
        }
        return false
    }
}
