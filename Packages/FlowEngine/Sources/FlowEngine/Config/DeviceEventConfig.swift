// DeviceEventConfig — the typed config of the Device Event trigger (PRD §7.1 T1).
//
// `device_id` is a DAL device id or the sentinel `"any"` (ADR 0032 §2): one trigger for every device that reports
// `capability`, current and future, a config value rather than a new node type (ADR 0005). `capability` stays
// required. `any` with a chatty capability (`on_off`, `motion`) runs the Flow on every device reporting it, which
// is why the canvas subtitle reads "Any device · <capability>".

/// T1 Device Event: starts a Run when a device capability changes or meets a condition (PRD §7.1 T1;
/// field kinds from `mockups/shared/sample-flow.js` `ACTION_TYPES.device_event`).
public struct DeviceEventConfig: ActionConfig {
    /// When a capability change fires the trigger (PRD §7.1 T1 `condition`).
    public enum Condition: String, CaseIterable, Sendable, Hashable {
        /// Any change of value; `value` is ignored.
        case changed
        /// The new value equals `value`.
        case equals
        /// The new value is greater than `value`.
        case greaterThan = "greater_than"
        /// The new value is less than `value`.
        case lessThan = "less_than"
        /// The new value lies within `value`, a `[low, high]` pair.
        case between
        /// The value moves from at or below `value` to above it.
        case crossesAbove = "crosses_above"
        /// The value moves from at or above `value` to below it.
        case crossesBelow = "crosses_below"
    }

    public static let actionType = ActionType.deviceEvent

    /// The `device_id` sentinel that matches every device reporting `capability` (ADR 0032 §2).
    public static let anyDevice = "any"

    /// The DAL device id (`homekit:<accessory>:<service>`, PRD §6), or ``anyDevice``.
    public var deviceID: String
    /// The capability watched (`motion`, `brightness`, …, PRD §6).
    public var capability: String
    /// When the trigger fires; `changed` when absent (mockup default).
    public var condition: Condition
    /// The comparison value: any JSON for `equals`, a number for the ordering conditions, a `[low, high]`
    /// pair of numbers for `between`, `nil` for `changed` (PRD §7.1 T1 `value(s)`). A `{{ … }}` string is
    /// accepted for every condition and checked when rendered (the mockup's field kind is `template`).
    public var value: JSONValue?
    /// Quiet period before firing, in milliseconds; 0 when absent (PRD §7.1 T1).
    public var debounceMs: Int
    /// Whether an unchanged value reported again is ignored; true when absent (PRD §7.1 T1).
    public var onlyIfChanged: Bool

    /// Whether the trigger watches every device reporting `capability` (`device_id` is ``anyDevice``).
    public var matchesAnyDevice: Bool {
        deviceID == Self.anyDevice
    }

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
        "capability_name": ShapeLeaf.string,
        "value": ShapeLeaf.any,
        "value_text": ShapeLeaf.string,
        "previous_value": ShapeLeaf.any,
        "previous_value_text": ShapeLeaf.string,
        "changed_at": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        deviceID = reader.string("device_id", required: true) ?? ""
        capability = reader.string("capability", required: true) ?? ""
        condition = reader.choice("condition", default: .changed)
        debounceMs = reader.integer("debounce_ms", minimum: 0) ?? 0
        onlyIfChanged = reader.bool("only_if_changed", default: true)
        value = Self.readValue(for: condition, &reader)
    }

    private static func readValue(for condition: Condition, _ reader: inout ConfigReader) -> JSONValue? {
        switch condition {
        case .changed:
            return nil
        case .equals:
            return reader.required("value")
        case .between:
            guard let value = reader.required("value") else { return nil }
            guard !TemplateField.isTemplate(value) else { return value }
            guard let pair = value.arrayValue, pair.count == 2, let low = pair[0].doubleValue,
                  let high = pair[1].doubleValue
            else {
                reader.report("value", "expected a [low, high] pair of numbers for \"between\".")
                return nil
            }
            if low > high {
                reader.report("value", "the low bound must not exceed the high bound.")
            }
            return value
        case .greaterThan, .lessThan, .crossesAbove, .crossesBelow:
            guard let value = reader.required("value") else { return nil }
            if value.doubleValue == nil, !TemplateField.isTemplate(value) {
                reader.reportType("value", expected: "a number for \"\(condition.rawValue)\"", got: value)
            }
            return value
        }
    }
}
