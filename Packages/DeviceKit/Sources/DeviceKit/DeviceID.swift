// DeviceID — stable device identifier (PRD §12: "Device IDs are stable: `homekit:<accessory-UUID>:<service-UUID>`").

/// A stable, globally addressable device identifier of the form `<backend>:<accessory>:<service>`
/// (PRD §12). The shape is backend-agnostic: `HomeKitAdapter` fills `accessory`/`service` with real
/// HomeKit UUIDs, but other backends (Home Assistant, Matter — ADR 0007) may use their own id
/// schemes for those two components, so UUID-ness is deliberately not enforced here — only that the
/// value has exactly three non-empty, colon-separated parts.
public struct DeviceID: RawRepresentable, Sendable, Hashable, Codable, CustomStringConvertible {
    public let rawValue: String

    /// Parses `rawValue` as `backend:accessory:service`. Fails unless there are exactly three
    /// colon-separated parts and none of them is empty.
    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty }) else { return nil }
        self.rawValue = rawValue
    }

    /// Builds a device ID from its three components directly.
    public init(backend: String, accessory: String, service: String) {
        rawValue = "\(backend):\(accessory):\(service)"
    }

    /// The backend identifier component, e.g. `"homekit"`.
    public var backend: String {
        String(rawValue.split(separator: ":", omittingEmptySubsequences: false)[0])
    }

    /// The accessory identifier component.
    public var accessory: String {
        String(rawValue.split(separator: ":", omittingEmptySubsequences: false)[1])
    }

    /// The service identifier component.
    public var service: String {
        String(rawValue.split(separator: ":", omittingEmptySubsequences: false)[2])
    }

    public var description: String {
        rawValue
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = DeviceID(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid device id \"\(raw)\"; expected \"backend:accessory:service\""
            )
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
