// ActionCategory — the five colour/grouping families of the 13 action types (DESIGN §2.4).

/// The category an action type belongs to; drives the node stripe colour, the tray grouping and the
/// palette sections (DESIGN §2.4 `cat.*` tokens, §3; `mockups/shared/sample-flow.js` `CATEGORIES`).
public enum ActionCategory: String, CaseIterable, Sendable, Codable {
    /// `device_event`, `schedule`, `webhook` — the three triggers (PRD §7.1).
    case trigger
    /// `device_action` (PRD §7.2 A2).
    case device
    /// `condition`, `delay`, `send_to_flow`, `approval` (PRD §7.2 A3, A5, A8; ADR 0040 §2).
    case logic
    /// `transform`, `store` (PRD §7.2 A4, A6).
    case data
    /// `http_request`, `notify`, `run_command` (PRD §7.2 A1, A7; ADR 0042 §2).
    case io

    /// The section title used by the action tray and the ⌘K palette
    /// (`mockups/shared/sample-flow.js` `CATEGORIES`).
    public var label: String {
        switch self {
        case .trigger: "Triggers"
        case .device: "Devices"
        case .logic: "Logic"
        case .data: "Data"
        case .io: "I/O"
        }
    }
}
