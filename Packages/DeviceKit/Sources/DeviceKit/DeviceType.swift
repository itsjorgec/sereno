// DeviceType — normalized device kind, an open set (PRD §12: "Device" definition; §6 "type").

/// The kind of device (`"light"`, `"sensor"`, …). An open set — `HomeKitAdapter` and future backends
/// may report types beyond the constants below — so it is a `RawRepresentable` wrapper rather than a
/// closed enum, unlike `Capability` (PRD §12, which is explicitly closed).
public struct DeviceType: RawRepresentable, Sendable, Hashable, Codable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// PRD §12 devices example set, mirrored by `mockups/shared/sample-flow.js` device `type` fields.
    public static let light = DeviceType("light")
    public static let sensor = DeviceType("sensor")
    public static let outlet = DeviceType("outlet")
    public static let lock = DeviceType("lock")
    public static let garageDoor = DeviceType("garage_door")
    public static let humidifier = DeviceType("humidifier")
    public static let thermostat = DeviceType("thermostat")
    public static let `switch` = DeviceType("switch")
    public static let fan = DeviceType("fan")
    /// HomeKit service kinds added for `HomeKitMapping` (ADR 0025 §1; `HAPService.deviceType(forService:)`).
    public static let door = DeviceType("door")
    public static let window = DeviceType("window")
    public static let windowCovering = DeviceType("window_covering")
    public static let doorbell = DeviceType("doorbell")
    public static let button = DeviceType("button")
    public static let unknown = DeviceType("unknown")
}
