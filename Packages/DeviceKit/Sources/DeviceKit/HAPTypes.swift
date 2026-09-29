/// Real HomeKit Accessory Protocol service UUIDs used by the fixture devices and the Phase 0
/// mockups (`mockups/shared/sample-flow.js`, the `S` table). `HomeKitAdapter` matches on these when
/// it maps a HomeKit service to a `Device`.
public enum HAPService {
    public static let motion = "00000085-0000-1000-8000-0026BB765291"
    public static let light = "00000043-0000-1000-8000-0026BB765291"
    public static let lock = "00000045-0000-1000-8000-0026BB765291"
    public static let contact = "00000080-0000-1000-8000-0026BB765291"
    public static let temperature = "0000008A-0000-1000-8000-0026BB765291"
    public static let airQuality = "0000008D-0000-1000-8000-0026BB765291"
    public static let garageDoor = "00000041-0000-1000-8000-0026BB765291"
    public static let leak = "00000083-0000-1000-8000-0026BB765291"
    public static let outlet = "00000047-0000-1000-8000-0026BB765291"
    public static let humidifier = "000000BD-0000-1000-8000-0026BB765291"
    public static let occupancy = "00000086-0000-1000-8000-0026BB765291"

    /// Default service→capability mapping (PRD §12: "`HomeKitAdapter` maps HomeKit
    /// services/characteristics → capabilities; unmapped characteristics surface as
    /// `custom("<UUID>")`"). This is a coarse, testable starting point keyed on the service alone;
    /// the real adapter maps per characteristic later (Phase 1 step 3, checkpoint (d)). Unknown
    /// services return `[]`, which is not itself an error — the adapter still exposes the service's
    /// individual characteristics as `custom(...)`.
    public static func capabilities(forService uuid: String) -> [Capability] {
        capabilitiesByService[uuid] ?? []
    }

    private static let capabilitiesByService: [String: [Capability]] = [
        motion: [.motion, .battery],
        light: [.onOff, .brightness, .colorTemperature],
        lock: [.lock, .battery],
        contact: [.contact, .battery],
        temperature: [.temperature, .humidity, .battery],
        airQuality: [.airQuality, .co2, .temperature, .humidity],
        garageDoor: [.targetPosition, .currentPosition, .contact],
        leak: [.leak, .battery],
        outlet: [.onOff, .powerState],
        humidifier: [.onOff, .humidity],
        occupancy: [.occupancy],
    ]
}

/// Reserved for characteristic-level HAP UUID constants. Neither the PRD nor the Phase 0 mockups
/// (`mockups/shared/sample-flow.js`) enumerate individual characteristic UUIDs — only the service
/// UUIDs in `HAPService` — so this is an empty placeholder until `HomeKitAdapter`'s real
/// characteristic mapping (Phase 1 step 3) needs one. See the DeviceKit report's "Decisions needed".
public enum HAPCharacteristic {}
