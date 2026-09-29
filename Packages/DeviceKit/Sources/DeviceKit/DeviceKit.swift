// DeviceKit — Device Abstraction Layer protocols and models (PRD §12, ADR 0007/0016).
//
// Re-exported so `HomeKitAdapter` and `SimulatedBackend` (which depend only on `DeviceKit`, not
// `FlowEngine`, per `Package.swift`) get `JSONValue` — used throughout the public DAL API — from
// `import DeviceKit` alone.
@_exported import FlowEngine

public enum DeviceKit {
    /// Backend identifier of the only shipped backend (PRD §12).
    public static let homeKitBackendID = "homekit"
}
