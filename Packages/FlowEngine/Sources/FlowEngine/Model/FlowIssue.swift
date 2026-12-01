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
        /// A `{{ … }}` string in an action's config does not parse — an error, because the runner could
        /// not render it (ADR 0022 §6, PRD §10 "import validates template syntax").
        case templateSyntax = "template_syntax"
        /// A template reference's root is neither a built-in nor an action in this Flow; it resolves to
        /// `null` (ADR 0022 §6, PRD §8).
        case unresolvedReference = "unresolved_reference"
        /// A template references an action that is not on this action's upstream path; it resolves to
        /// `null` when that branch did not run (ADR 0022 §6, DESIGN §8 grey pill).
        case offPathReference = "off_path_reference"
        /// An action's slug is a template keyword or the `item` element root, so no template could
        /// ever reference it (ADR 0022 §6 "Reserved slugs").
        case reservedSlug = "reserved_slug"
        /// An action's config is missing a required key, has a value of the wrong type, an unknown option or a
        /// malformed value (PRD §7, §8 "validated at edit time"; ``ActionConfigs``).
        case invalidConfig = "invalid_config"
        /// A `schedule` action in `sunrise` or `sunset` mode while no location is set (ADR 0024); only with a
        /// ``FlowValidationContext`` that knows the location.
        case locationRequired = "location_required"
        /// A credential reference (`{{ credentials.x }}`, `$credential:x`, a webhook `secret`) names a
        /// credential that does not exist; only with a context that knows the credential names.
        case unknownCredential = "unknown_credential"
        /// A `send_to_flow` targets a slug that is neither another Flow nor this one; only with a context
        /// that knows the Flow slugs.
        case unknownFlow = "unknown_flow"
        /// A Device Event's threshold `value` is a template that refers to a root (`{{ env.limit }}`); it is
        /// rendered once at registration with no context, so it is `null` and the trigger never fires.
        case triggerValueReference = "trigger_value_reference"
        /// A device field names a device of another home than the Flow's (ADR 0041 §4): only possible from the
        /// home assignment or a hand-edited document. The device keeps working; only with a context that knows
        /// the devices' homes and a Flow that has a home.
        case deviceInOtherHome = "device_in_other_home"
        /// A Webhook trigger's `path` is already used by another Flow's Webhook trigger, in any home (ADR 0041 §3):
        /// there is one listener and `/hooks/<path>` carries no home. An error; only with a context that knows the
        /// other Flows' paths.
        case webhookPathTaken = "webhook_path_taken"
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
    /// For template findings, the path of the config field holding the template — `payload.row`,
    /// `rules[0].left`, `headers["X-Api-Key"]` — so the inspector can put the pill on the right
    /// field (DESIGN §8, ADR 0022 §6).
    public var field: String?
    /// For template findings, the UTF-16 range inside that field's string (ADR 0022 §3, §6).
    public var range: SourceRange?

    /// Creates an issue.
    public init(
        severity: Severity,
        code: Code,
        message: String,
        action: Slug? = nil,
        edge: Edge? = nil,
        field: String? = nil,
        range: SourceRange? = nil
    ) {
        self.severity = severity
        self.code = code
        self.message = message
        self.action = action
        self.edge = edge
        self.field = field
        self.range = range
    }
}
