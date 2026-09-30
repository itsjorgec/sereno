// DeviceActionConfig — the typed config of the Device Action (PRD §7.2 A2).

/// A2 Device Action: writes a value to a device capability and verifies it (PRD §7.2 A2; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.device_action`).
public struct DeviceActionConfig: ActionConfig {
    public static let actionType = ActionType.deviceAction

    /// The target devices: `device_id`, or every entry of `device_ids[]` (PRD §7.2 A2). Never empty once
    /// decoded.
    public var deviceIDs: [String]
    /// The capability written (`brightness`, `on_off`, …, PRD §6).
    public var capability: String
    /// The value written: a JSON literal or a `{{ … }}` template rendered at run time (PRD §7.2 A2).
    public var value: JSONValue
    /// Whether the write is read back and confirmed; true when absent (PRD §7.2 A2).
    public var verify: Bool
    /// The transition time in milliseconds, for capabilities that support one; `nil` when absent.
    public var transitionMs: Int?

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "device": ShapeLeaf.device,
        "capability": ShapeLeaf.string,
        "requested_value": ShapeLeaf.any,
        "confirmed_value": ShapeLeaf.any,
        "verified": ShapeLeaf.boolean,
        "latency_ms": ShapeLeaf.number,
    ]

    private init(reading reader: inout ConfigReader) {
        deviceIDs = Self.devices(&reader)
        capability = reader.string("capability", required: true) ?? ""
        value = reader.required("value") ?? .null
        verify = reader.bool("verify", default: true)
        transitionMs = reader.integer("transition_ms", minimum: 0)
    }

    /// Exactly one of `device_id` and a non-empty `device_ids[]`.
    private static func devices(_ reader: inout ConfigReader) -> [String] {
        switch (reader.value("device_id"), reader.value("device_ids")) {
        case (nil, nil):
            reader.report("device_id", "is required (or device_ids).")
            return []
        case (.some, .some):
            reader.report("device_ids", "use device_id or device_ids, not both.")
            return []
        case (.some, nil):
            guard let deviceID = reader.string("device_id", required: true) else { return [] }
            return [deviceID]
        case (nil, .some):
            reader.rejectEmptyList("device_ids", noun: "device")
            return reader.stringList("device_ids") ?? []
        }
    }
}
