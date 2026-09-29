// FlowIssue — one finding from ``Flow/validate()`` (PRD §7.2 A8, §11.6, DESIGN §8).

/// A problem found in a Flow at edit or save time. Errors block a correct run; warnings are shown in
/// the inspector's validation banner (DESIGN §8) and, for cycles, at save time (PRD §7.2 A8).
public struct FlowIssue: Sendable, Hashable {
    /// How bad the finding is (DESIGN §8: errors in `danger`, warnings in `warning`).
    public enum Severity: String, CaseIterable, Sendable, Hashable {
        /// The Flow is malformed; the canvas and the runner cannot rely on it.
        case error
        /// The Flow runs, but probably not the way the author intended.
        case warning
    }

    /// A stable machine-readable code, suitable for tests and for localised message lookup later.
    public enum Code: String, CaseIterable, Sendable, Hashable {
        /// Two actions share one slug (PRD §9.1 `UNIQUE(flow_id, slug)`).
        case duplicateSlug = "duplicate_slug"
        /// The Flow's own slug breaks the grammar (DESIGN §8). Unreachable while ``Slug`` enforces it.
        case invalidFlowSlug = "invalid_flow_slug"
        /// An edge leaves an action the Flow does not contain.
        case edgeFromUnknownAction = "edge_from_unknown_action"
        /// An edge arrives at an action the Flow does not contain.
        case edgeToUnknownAction = "edge_to_unknown_action"
        /// An edge arrives at a trigger, which has no input port (D-02, DESIGN §5).
        case edgeIntoTrigger = "edge_into_trigger"
        /// An edge leaves a port the source type does not offer (PRD §7.2 A3, D-02).
        case edgeFromInvalidPort = "edge_from_invalid_port"
        /// An edge connects an action to itself — "a node cannot connect to itself" (DESIGN §5).
        case selfEdge = "self_edge"
        /// The Flow-return marker points at an action the Flow does not contain (D-06).
        case returnActionUnknown = "return_action_unknown"
        /// The Flow, or one of its actions, has a blank name (PRD §6).
        case emptyName = "empty_name"
        /// The same `(from, port, to)` triple appears more than once (DESIGN §5).
        case duplicateEdge = "duplicate_edge"
        /// The Flow has no trigger, so nothing can start a Run (PRD §7.1).
        case noTrigger = "no_trigger"
        /// The action cannot be reached from any trigger (PRD §6.1).
        case unreachableAction = "unreachable_action"
        /// The Flow contains a cycle — a warning at save time, a hard stop at run time
        /// (PRD §7.2 A8, ADR 0006).
        case cycle
        /// A trigger is disabled, so it will not start Runs (PRD §6).
        case disabledTrigger = "disabled_trigger"
    }

    /// Whether the finding blocks a correct run.
    public var severity: Severity
    /// The machine-readable code.
    public var code: Code
    /// A human-readable, English message for the validation banner (DESIGN §8).
    public var message: String
    /// The action the finding is about, when there is one.
    public var action: Slug?
    /// The edge the finding is about, when there is one.
    public var edge: Edge?

    /// Creates an issue.
    public init(severity: Severity, code: Code, message: String, action: Slug? = nil, edge: Edge? = nil) {
        self.severity = severity
        self.code = code
        self.message = message
        self.action = action
        self.edge = edge
    }
}
