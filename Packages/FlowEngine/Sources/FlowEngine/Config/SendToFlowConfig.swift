// SendToFlowConfig — the typed config of the Send to Flow action (PRD §7.2 A8, ADR 0006, D-32).

/// A8 Send to Flow: runs another Flow with a payload, waiting for its return or not (PRD §7.2 A8; field kinds
/// from `mockups/shared/sample-flow.js` `ACTION_TYPES.send_to_flow`). The `wait` bound is the common
/// `timeout_seconds` (D-32). Depth, self-wait and cycle rules are the runner's (ADR 0006).
public struct SendToFlowConfig: ActionConfig {
    /// Whether the caller waits for the target's return (PRD §7.2 A8 `mode`).
    public enum Mode: String, CaseIterable, Sendable, Hashable {
        /// Wait and emit the target Flow's Return value.
        case wait
        /// Enqueue the target run and emit `{ "run_id" }`.
        case fireAndForget = "fire_and_forget"
    }

    public static let actionType = ActionType.sendToFlow

    /// The target Flow's slug, as written; resolved against the Flow library at run time.
    public var targetFlow: String
    /// The payload handed to the target's trigger: a JSON document whose strings may be templates; an empty
    /// object when absent.
    public var payload: JSONValue
    /// The mode; `wait` when absent (mockup default).
    public var mode: Mode

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// Open: `wait` emits whatever the target returns, `fire_and_forget` emits `{ "run_id" }`, and a declared
    /// shape cannot depend on the mode.
    public static let declaredOutputShape = ShapeLeaf.any

    private init(reading reader: inout ConfigReader) {
        targetFlow = reader.string("target_flow", required: true) ?? ""
        payload = reader.value("payload") ?? [:]
        mode = reader.choice("mode", default: .wait)
    }
}
