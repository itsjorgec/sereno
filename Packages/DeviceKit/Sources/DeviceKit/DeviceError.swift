import FlowEngine

/// Errors a `DeviceBackend` or `DeviceHub` throws (PRD §7.1 T1 reliability, §7.2 A2 "Unreachable
/// device = error event with `code: "device_unreachable"`", §7 error events `{ error: { code,
/// message, action } }`).
public enum DeviceError: Error, Sendable, Hashable {
    case deviceNotFound(DeviceID)
    case unsupportedCapability(DeviceID, Capability)
    case notWritable(Capability)
    case invalidValue(Capability, JSONValue)
    case unreachable(DeviceID)
    case backendUnavailable(backend: String, reason: String)
    case backendNotFound(String)

    /// A stable, snake_case error code suitable for an action's error event (PRD §7). Matches PRD
    /// §7.2 A2 exactly for `unreachable` → `"device_unreachable"`.
    public var code: String {
        switch self {
        case .deviceNotFound: "device_not_found"
        case .unsupportedCapability: "unsupported_capability"
        case .notWritable: "not_writable"
        case .invalidValue: "invalid_value"
        case .unreachable: "device_unreachable"
        case .backendUnavailable: "backend_unavailable"
        case .backendNotFound: "backend_not_found"
        }
    }

    /// A human-readable message suitable for the error event's `message` field and the run log.
    public var message: String {
        switch self {
        case let .deviceNotFound(id):
            "Device not found: \(id)"
        case let .unsupportedCapability(id, capability):
            "\(id) does not support capability \(capability.stringValue)"
        case let .notWritable(capability):
            "Capability \(capability.stringValue) is not writable"
        case let .invalidValue(capability, _):
            // Names the capability, never the value: the message reaches run steps and logs (ADR 0022 §7).
            "The value is not valid for \(capability.stringValue)."
        case let .unreachable(id):
            "Device \(id) is unreachable"
        case let .backendUnavailable(backend, reason):
            "Backend \(backend) is unavailable: \(reason)"
        case let .backendNotFound(backend):
            "No backend registered for id \(backend)"
        }
    }
}
