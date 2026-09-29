// DeviceKit — Device Abstraction Layer protocols and models (PRD §12, ADR 0007/0016).
//
// `JSONValue` (FlowEngine) is the value type throughout the DAL's public API; clients import
// FlowEngine alongside DeviceKit to name it (ADR 0016: DeviceKit depends on FlowEngine).

public enum DeviceKit {
    /// Backend identifier of the only shipped backend (PRD §12).
    public static let homeKitBackendID = "homekit"
}
