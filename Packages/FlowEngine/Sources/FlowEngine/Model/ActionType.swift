// ActionType — the closed set of 11 action types (PRD §7.3, ADR 0005).

/// One of the eleven action types the MVP ships: three triggers and eight actions
/// (PRD §7.1–§7.3, ADR 0005). The set is closed; `allCases` is declaration order, which is the order
/// the tray and the ⌘K palette use (`mockups/shared/sample-flow.js` `ACTION_TYPES`).
public enum ActionType: String, CaseIterable, Sendable, Codable {
    /// T1, starts a Run from a device capability change (PRD §7.1).
    case deviceEvent = "device_event"
    /// T2, starts a Run on a cron / interval / daily / solar schedule (PRD §7.1).
    case schedule
    /// T3, starts a Run from a local HTTP request (PRD §7.1).
    case webhook
    /// A1, calls an HTTP endpoint (PRD §7.2).
    case httpRequest = "http_request"
    /// A2, writes a device capability and verifies it (PRD §7.2).
    case deviceAction = "device_action"
    /// A3, evaluates rules and routes to `true` / `false` (PRD §7.2).
    case condition
    /// A4, builds a new JSON event from upstream data (PRD §7.2).
    case transform
    /// A5, waits before continuing (PRD §7.2).
    case delay
    /// A6, writes a row to a local SQLite table (PRD §7.2).
    case store
    /// A7, sends a local macOS notification (PRD §7.2).
    case notify
    /// A8, runs another Flow and optionally waits for its return (PRD §7.2, ADR 0006).
    case sendToFlow = "send_to_flow"

    /// The colour / grouping family of the type (DESIGN §2.4).
    public var category: ActionCategory {
        switch self {
        case .deviceEvent, .schedule, .webhook: .trigger
        case .deviceAction: .device
        case .condition, .delay, .sendToFlow: .logic
        case .transform, .store: .data
        case .httpRequest, .notify: .io
        }
    }

    /// Whether the type starts a Run rather than continuing one (PRD §7.1).
    public var isTrigger: Bool {
        category == .trigger
    }

    /// The human-readable type name shown on the node, the tray and the inspector header
    /// (`mockups/shared/sample-flow.js` `ACTION_TYPES[*].label`).
    public var label: String {
        switch self {
        case .deviceEvent: "Device Event"
        case .schedule: "Schedule"
        case .webhook: "Webhook"
        case .httpRequest: "HTTP Request"
        case .deviceAction: "Device Action"
        case .condition: "Condition"
        case .transform: "Transform"
        case .delay: "Delay"
        case .store: "Store"
        case .notify: "Notify"
        case .sendToFlow: "Send to Flow"
        }
    }

    /// The one-line description shown under the inspector header and in the ⌘K palette
    /// (DESIGN §8; `mockups/shared/sample-flow.js` `ACTION_TYPES[*].description`).
    public var summaryDescription: String {
        switch self {
        case .deviceEvent: "Starts a Run when a device capability changes or meets a condition."
        case .schedule: "Starts a Run on a cron, interval, daily time, or solar event."
        case .webhook: "Starts a Run when an HTTP request hits a local URL."
        case .httpRequest: "Calls an HTTP endpoint and emits the response."
        case .deviceAction: "Writes a value to a device capability and verifies it."
        case .condition: "Evaluates rules and routes to the true or false port."
        case .transform: "Builds a new JSON event from upstream data."
        case .delay: "Waits before continuing. Does not survive app restart in MVP."
        case .store: "Writes a row to a local SQLite table."
        case .notify: "Sends a local macOS notification."
        case .sendToFlow: "Runs another Flow with a payload, waiting for its return or not."
        }
    }

    /// The non-error output ports the type offers, left to right on the node (PRD §7.2 A3, DESIGN §3).
    public var outputPorts: [Port] {
        switch self {
        case .condition: [.true, .false]
        default: [.default]
        }
    }

    /// Whether the type has an input port. Triggers do not (D-02, DESIGN §3, §5).
    public var hasInputPort: Bool {
        !isTrigger
    }

    /// Whether the type has an `error` output port. Triggers do not (D-02; PRD §7 "every action"
    /// covers the eight actions).
    public var hasErrorPort: Bool {
        !isTrigger
    }

    /// Whether an edge may leave this type on `outputPort`: one of `outputPorts`, or `error` on any
    /// non-trigger (PRD §7, D-02).
    public func accepts(outputPort: Port) -> Bool {
        outputPorts.contains(outputPort) || (outputPort == .error && hasErrorPort)
    }
}
