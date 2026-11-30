// InspectorProblems — every problem of one action, each shown once (D-137, D-138): a problem on a field the form
// shows sits under that field; a problem with no field is the thin top line (or, for HTTP Request, a row of the
// header's problems pill). Replaces the validation banner. The engine is the only validator: this reads
// `EditorDocument.issues` and never re-validates. UIKit-free.

import FlowEngine

public struct InspectorProblem: Sendable, Hashable, Identifiable {
    public enum Severity: Int, Sendable, Hashable, Comparable {
        case error
        case warning
        case note

        public static func < (lhs: Severity, rhs: Severity) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Where the problem is drawn.
    public enum Placement: Sendable, Hashable {
        /// Under its field, as a message line.
        case inline
        /// On its field, by the field's own control (the device field's "choose a device" line): never repeated.
        case byControl
        /// No field: the thin top line or the pill's list.
        case fieldless
    }

    public var text: String
    public var severity: Severity
    /// The top-level config key of the field it belongs to; `nil` for a field-less problem.
    public var fieldKey: String?
    public var placement: Placement
    /// Whether "Show on canvas ›" helps (a graph problem: unreachable, a cycle, an edge).
    public var showsOnCanvas: Bool
    public var id: String

    init(
        _ text: String, _ severity: Severity, fieldKey: String? = nil, placement: Placement = .fieldless,
        showsOnCanvas: Bool = false, id: String
    ) {
        self.text = text
        self.severity = severity
        self.fieldKey = fieldKey
        self.placement = fieldKey == nil ? .fieldless : placement
        self.showsOnCanvas = showsOnCanvas
        self.id = id
    }
}

public struct InspectorProblems: Sendable, Hashable {
    public private(set) var problems: [InspectorProblem] = []

    /// Graph findings that point at the canvas rather than a field.
    static let canvasCodes: Set<FlowIssue.Code> = [
        .unreachableAction, .cycle, .duplicateEdge, .selfEdge, .edgeFromInvalidPort, .edgeFromUnknownAction,
        .edgeIntoTrigger, .edgeToUnknownAction, .disabledTrigger,
    ]

    static let templateCodes: Set<FlowIssue.Code> = [.templateSyntax, .unresolvedReference, .offPathReference]

    /// The problems of `action` among `issues`. `fieldKeys` are the top-level config keys that have a row on
    /// screen; by default the visible rows of `type` for `config`, plus the common keys for HTTP Request (its
    /// Settings tab holds them, D-138).
    public init(
        issues: [FlowIssue], action: Slug, type: ActionType, config: [String: JSONValue],
        fieldKeys: Set<String>? = nil
    ) {
        let keys = fieldKeys ?? Self.fieldKeys(type: type, config: config)
        let own = issues.filter { $0.action == action }
        var found: [InspectorProblem] = []

        // Template findings: one line per field and kind ("2 unresolved references"), as the pills already mark
        // where in the text they are.
        var templateOrder: [String?] = []
        var templateGroups: [String?: [FlowIssue]] = [:]
        for issue in own where Self.templateCodes.contains(issue.code) {
            let key = issue.field.map(InspectorFieldCoding.topLevelKey(of:)).flatMap { keys.contains($0) ? $0 : nil }
            if templateGroups[key] == nil {
                templateOrder.append(key)
            }
            templateGroups[key, default: []].append(issue)
        }
        for key in templateOrder {
            let summary = TemplateValidationSummary(flowIssues: templateGroups[key] ?? [], action: action)
            let lines: [(text: String?, severity: InspectorProblem.Severity)] = [
                (summary.syntaxLine, .error), (summary.unresolvedLine, .warning), (summary.offPathLine, .note),
            ]
            for line in lines {
                if let text = line.text {
                    found.append(InspectorProblem(
                        text, line.severity, fieldKey: key, placement: .inline,
                        id: "template:\(key ?? ""):\(line.severity)"
                    ))
                }
            }
        }

        for (index, issue) in own.enumerated() where !Self.templateCodes.contains(issue.code) {
            let severity: InspectorProblem.Severity = issue.severity == .error ? .error : .warning
            let key = issue.field.map(InspectorFieldCoding.topLevelKey(of:)).flatMap { keys.contains($0) ? $0 : nil }
            let text = key == nil ? Self.fieldlessText(issue, type: type, config: config)
                : Self.fieldMessage(issue, type: type, config: config)
            found.append(InspectorProblem(
                text, severity, fieldKey: key, placement: .inline,
                showsOnCanvas: Self.canvasCodes.contains(issue.code), id: "issue:\(index):\(issue.code.rawValue)"
            ))
        }

        let ids = InspectorFieldCoding.deviceIDs(in: config)
        if let open = ids.lazy.compactMap(UnmappedRef.ref(in:)).first {
            let key = keys.contains("device_ids") && config["device_ids"] != nil ? "device_ids" : "device_id"
            found.append(InspectorProblem(
                DeviceFieldText.importLine(ref: open), .warning, fieldKey: key, placement: .byControl,
                id: "device:open"
            ))
        }

        problems = found.enumerated().sorted { lhs, rhs in
            lhs.element.severity == rhs.element.severity ? lhs.offset < rhs.offset
                : lhs.element.severity < rhs.element.severity
        }.map(\.element)
    }

    /// The top-level keys with a row on screen for `type` and `config`.
    public static func fieldKeys(type: ActionType, config: [String: JSONValue]) -> Set<String> {
        var keys = Set(ActionSchemas.visibleFields(for: type, config: config).flatMap(\.writtenKeys))
        if type == .httpRequest {
            keys.formUnion(ActionSchemas.commonKeys)
        }
        return keys
    }

    public var isEmpty: Bool {
        problems.isEmpty
    }

    public var count: Int {
        problems.count
    }

    public var hasError: Bool {
        problems.contains { $0.severity == .error }
    }

    /// "1 problem", "2 problems" (the HTTP Request pill, D-138).
    public var pillTitle: String {
        count == 1 ? "1 problem" : "\(count) problems"
    }

    /// The problems without a field: the thin top line (D-137) or the pill's "Show on canvas ›" rows.
    public var fieldless: [InspectorProblem] {
        problems.filter { $0.placement == .fieldless }
    }

    /// The problems that belong to a field on screen.
    public var onFields: [InspectorProblem] {
        problems.filter { $0.placement != .fieldless }
    }

    /// The lines drawn under the row that writes `keys`; a problem its control already shows is left out.
    public func messages(forKeys keys: [String]) -> [InspectorProblem] {
        let wanted = Set(keys)
        return problems.filter { $0.placement == .inline && $0.fieldKey.map(wanted.contains) == true }
    }

    /// Whether any problem (shown by the row or by its control) belongs to `keys`: the tab dot (D-138).
    public func hasProblem(inKeys keys: some Sequence<String>) -> Bool {
        let wanted = Set(keys)
        return problems.contains { $0.fieldKey.map(wanted.contains) == true && $0.severity != .note }
    }

    /// The field "Jump to first ›" goes to: the first error on a field, else the first field problem.
    public var firstFieldKey: String? {
        onFields.first { $0.severity == .error }?.fieldKey ?? onFields.first?.fieldKey
    }

    // MARK: - Wording

    static func fieldlessText(_ issue: FlowIssue, type: ActionType, config: [String: JSONValue]) -> String {
        switch issue.code {
        case .unreachableAction: "Not reachable from any trigger."
        case .invalidConfig: fieldMessage(issue, type: type, config: config)
        default: issue.message
        }
    }

    static func schema(_ key: String, type: ActionType, config: [String: JSONValue]?) -> FieldSchema? {
        let visible = config.map { ActionSchemas.visibleFields(for: type, config: $0) } ?? []
        return visible.first { $0.key == key } ?? ActionSchemas.fields(for: type).first { $0.key == key }
    }

    /// An engine issue on a field as the sentence under that field ("Request URL is required.").
    static func fieldMessage(_ issue: FlowIssue, type: ActionType? = nil, config: [String: JSONValue]? = nil)
        -> String
    {
        guard let field = issue.field, let range = issue.message.range(of: "field \(field): ") else {
            return issue.message
        }
        let rest = String(issue.message[range.upperBound...])
        if type == .approval, let text = ApprovalForm.engineMessage(path: field, message: rest) {
            return text
        }
        let topKey = String(field.prefix { $0 != "." && $0 != "[" })
        if let type, let schema = schema(topKey, type: type, config: config) {
            return InspectorFieldMessages.text(path: field, message: rest, field: schema)
        }
        if let common = commonLabels[topKey] {
            return InspectorFieldMessages.sentence(subject: common, message: rest)
        }
        return field + ": " + rest
    }

    static let commonLabels = ["on_error": "On error", "retry": "Retry", "timeout_seconds": "Timeout"]
}
