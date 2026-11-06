// DeviceActionConfig — the typed config of the Device Action (PRD §7.2 A2; ADR 0033 §1–§3).

/// A2 Device Action: writes a value to a device capability and verifies it (`mode: "set"`, the default), or
/// reads a capability from one or several devices (`mode: "get"`, ADR 0033) (PRD §7.2 A2; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.device_action`).
///
/// In `get`, `value`, `verify` and `transition_ms` are ignored, not reported, so an imported Flow still runs
/// (ADR 0033 §1); `device_id` also accepts ``anyDevice``, which `set` rejects.
public struct DeviceActionConfig: ActionConfig {
    public static let actionType = ActionType.deviceAction

    /// What the action does with the capability (ADR 0033 §1).
    public enum Mode: String, CaseIterable, Sendable, Hashable {
        /// Write `value` and verify it (PRD §7.2 A2).
        case set
        /// Read the capability live; never writes (ADR 0033 §2).
        case get
    }

    /// The `device_id` sentinel for "every device that reports `capability`", valid in `get` only (ADR 0032 §2,
    /// ADR 0033 §1).
    public static let anyDevice = DeviceEventConfig.anyDevice

    /// `set` (the default, so every stored Flow is unchanged) or `get`.
    public var mode: Mode
    /// The target devices: `device_id`, or every entry of `device_ids[]` (PRD §7.2 A2). Never empty once
    /// decoded, except for `device_id: "any"` (``isAnyDevice``), where the devices are found at run time.
    public var deviceIDs: [String]
    /// `device_id` is ``anyDevice`` (only decodes in `get`).
    public var isAnyDevice: Bool
    /// The config lists its devices (`device_ids[]` of any length, or `"any"`), so the action emits one event
    /// over every device instead of the result itself (ADR 0033 §3; for `get`, the failure policy too).
    public var isListForm: Bool
    /// The capability written or read (`brightness`, `on_off`, …, PRD §6).
    public var capability: String
    /// The value written: a JSON literal or a `{{ … }}` template rendered at run time (PRD §7.2 A2). `null` in
    /// `get`.
    public var value: JSONValue
    /// Whether the write is read back and confirmed; true when absent (PRD §7.2 A2). Not read in `get`.
    public var verify: Bool
    /// The transition time in milliseconds, for capabilities that support one; `nil` when absent or in `get`.
    public var transitionMs: Int?

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// The `set` event (PRD §7.2 A2 Emits); also the shape of a config whose mode is unknown.
    public static let declaredOutputShape: JSONValue = [
        "device": ShapeLeaf.device,
        "capability": ShapeLeaf.string,
        "requested_value": ShapeLeaf.any,
        "confirmed_value": ShapeLeaf.any,
        "verified": ShapeLeaf.boolean,
        "latency_ms": ShapeLeaf.number,
    ]

    /// One `get` reading: the Device Event trigger's event (PRD §7.1 T1) with `observed_at` and `error`
    /// (ADR 0033 §3, owner's change of 2026-11-05: no `stale`).
    public static let readingShape: JSONValue = [
        "device": ShapeLeaf.device,
        "capability": ShapeLeaf.string,
        "capability_name": ShapeLeaf.string,
        "value": ShapeLeaf.any,
        "value_text": ShapeLeaf.string,
        "previous_value": ShapeLeaf.any,
        "observed_at": ShapeLeaf.string,
        "error": ["code": ShapeLeaf.string, "message": ShapeLeaf.string],
    ]

    /// The `get` event of the list form: one element of `readings` describes every element.
    public static let readingsShape: JSONValue = [
        "capability": ShapeLeaf.string,
        "capability_name": ShapeLeaf.string,
        "readings": [readingShape],
        "count": ShapeLeaf.number,
        "failed_count": ShapeLeaf.number,
        "observed_at": ShapeLeaf.string,
    ]

    /// The event `config` emits (ADR 0033 §3): the `set` shape, a reading, or the readings. Reads the raw keys
    /// leniently, so a config being edited (even an invalid one) still gets the shape its mode implies.
    public static func declaredOutputShape(for config: [String: JSONValue]) -> JSONValue {
        guard config["mode"]?.stringValue == Mode.get.rawValue else { return declaredOutputShape }
        return isListForm(config) ? readingsShape : readingShape
    }

    private init(reading reader: inout ConfigReader) {
        mode = reader.choice("mode", default: .set)
        deviceIDs = Self.devices(&reader)
        isAnyDevice = deviceIDs == [Self.anyDevice] && reader.value("device_ids") == nil
        isListForm = Self.isListForm(reader.config)
        if mode == .set, isAnyDevice {
            reader.report("device_id", "\(JSONValue.quote(Self.anyDevice)) is only valid in get mode.")
        }
        capability = reader.string("capability", required: true) ?? ""
        switch mode {
        case .set:
            value = reader.required("value") ?? .null
            verify = reader.bool("verify", default: true)
            transitionMs = reader.integer("transition_ms", minimum: 0)
        case .get:
            value = .null
            verify = true
            transitionMs = nil
        }
        if isAnyDevice {
            deviceIDs = []
        }
    }

    /// `device_ids[]` is present (any length), or `device_id` is ``anyDevice``. Reads the raw keys leniently, so a
    /// config being edited gets the form it implies; the inspector's Get state note uses it too.
    public static func isListForm(_ config: [String: JSONValue]) -> Bool {
        if let list = config["device_ids"], !list.isNull {
            return true
        }
        return config["device_id"]?.stringValue == anyDevice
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
