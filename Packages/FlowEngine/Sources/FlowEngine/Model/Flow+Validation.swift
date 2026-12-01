// Flow validation — the edit-time and save-time checks (PRD §7.2 A8, §11.6, DESIGN §5, §8, D-02).

public extension Flow {
    /// Every problem found in the Flow, deterministic in order: Flow-level findings first, then one
    /// pass over the actions in declaration order, then their templates (ADR 0022 §6), then trigger thresholds
    /// that refer to other values, then their typed configs (PRD §7, ``ActionConfigs``), then one over the edges,
    /// then reachability and cycles (PRD §7.2 A8, DESIGN §5, §8).
    ///
    /// An empty result means the Flow is well formed. Errors block; warnings are advisory —
    /// notably a cycle, which PRD §7.2 A8 makes a save-time warning and a run-time hard stop.
    func validate() -> [FlowIssue] {
        validate(context: .unknown)
    }

    /// ``validate()`` plus the checks that need knowledge from outside the Flow: whether a location is
    /// set, which credentials exist, which other Flows of its home exist, which home each device is in and which
    /// webhook paths other Flows use (``FlowValidationContext``). The context findings come last, in action order;
    /// all are warnings except `webhook_path_taken` (ADR 0041 §3). With ``FlowValidationContext/unknown`` the
    /// result equals ``validate()``.
    func validate(context: FlowValidationContext) -> [FlowIssue] {
        let flowGraph = graph
        return flowIssues() + actionIssues() + templateIssues(flowGraph) + triggerValueIssues() + configIssues()
            + edgeIssues(flowGraph) + graphIssues(flowGraph) + contextIssues(context)
    }

    // MARK: - Flow level

    private func flowIssues() -> [FlowIssue] {
        var issues: [FlowIssue] = []
        if name.allSatisfy(\.isWhitespace) {
            issues.append(FlowIssue(severity: .error, code: .emptyName, message: "The Flow has no name."))
        }
        if let returnAction, !actions.contains(where: { $0.slug == returnAction }) {
            issues.append(FlowIssue(
                severity: .error,
                code: .returnActionUnknown,
                message: "The Flow return points at \"\(returnAction)\", which is not in this Flow.",
                action: returnAction
            ))
        }
        if !actions.contains(where: \.isTrigger) {
            issues.append(FlowIssue(
                severity: .warning,
                code: .noTrigger,
                message: "The Flow has no trigger, so nothing can start a Run."
            ))
        }
        return issues
    }

    // MARK: - Actions

    private func actionIssues() -> [FlowIssue] {
        var issues: [FlowIssue] = []
        var seen: Set<Slug> = []
        for action in actions {
            if !seen.insert(action.slug).inserted {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .duplicateSlug,
                    message: "More than one action uses the slug \"\(action.slug)\".",
                    action: action.slug
                ))
            }
            if action.name.allSatisfy(\.isWhitespace) {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .emptyName,
                    message: "Action \"\(action.slug)\" has no name.",
                    action: action.slug
                ))
            }
            if Slug.reserved.contains(action.slug.rawValue) {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .reservedSlug,
                    message: "Action \"\(action.slug)\" uses a reserved slug that no template can reference.",
                    action: action.slug
                ))
            }
            if action.isTrigger, !action.enabled {
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .disabledTrigger,
                    message: "Trigger \"\(action.slug)\" is disabled and will not start Runs.",
                    action: action.slug
                ))
            }
        }
        return issues
    }

    // MARK: - Templates

    /// Validates every `{{ … }}` string anywhere in every action's config against the action's scope:
    /// its upstream slugs from ``FlowGraph/ancestors(of:)``, every slug in the Flow, and the default
    /// built-ins (ADR 0022 §6, DESIGN §8 pills). Config keys are visited in sorted order so the result
    /// is deterministic. A Store with `each` also offers `item` (the element) to the fields under `row`,
    /// and only there (ADR 0033 §4).
    private func templateIssues(_ graph: FlowGraph) -> [FlowIssue] {
        let allSlugs = Set(actions.map(\.slug.rawValue))
        var issues: [FlowIssue] = []
        for action in actions {
            let templates = Flow.templateStrings(in: .object(action.config), at: "")
            guard !templates.isEmpty else { continue }
            let scope = TemplateScope(
                upstream: Set(graph.ancestors(of: action.slug).map(\.rawValue)),
                otherSlugs: allSlugs
            )
            var rowScope = scope
            let bindsItem = action.type == .store && StoreConfig.hasEach(action.config)
            if bindsItem {
                rowScope.builtins.insert(StoreConfig.eachElementRoot)
            }
            for (field, source) in templates {
                let fieldScope = bindsItem && Flow.isUnderRow(field) ? rowScope : scope
                issues += Template.validate(source, scope: fieldScope).map { issue in
                    FlowIssue(
                        severity: issue.severity == .error ? .error : .warning,
                        code: Flow.code(for: issue.kind),
                        message: "Action \"\(action.slug)\", field \(field): \(issue.message)",
                        action: action.slug,
                        field: field,
                        range: issue.range
                    )
                }
            }
        }
        return issues
    }

    /// Whether a field path from ``stringLeaves(in:at:)`` is `row` or lies under it (`row.x`, `row["a b"]`).
    private static func isUnderRow(_ field: String) -> Bool {
        field == "row" || field.hasPrefix("row.") || field.hasPrefix("row[")
    }

    /// A Device Event's threshold (`value`) is rendered once, when the trigger registers, with no context: no
    /// event and no other value exists yet, so any reference renders to `null` and the trigger never fires
    /// (`DeviceTriggerRegistration.parse`). A template whose expressions refer to no root (`{{ 50 + 10 }}`) is
    /// fine; one with a syntax error is left to ``templateIssues(_:)``. `changed` ignores `value`.
    private func triggerValueIssues() -> [FlowIssue] {
        actions.compactMap { action in
            guard action.type == .deviceEvent,
                  action.config["condition"]?.stringValue.map({ $0 != DeviceEventConfig.Condition.changed.rawValue })
                  ?? false,
                  let value = action.config["value"]
            else { return nil }
            let refers = Flow.templateStrings(in: value, at: "value").contains { _, source in
                guard let program = try? Template.parse(source) else { return false }
                return !Template.references(in: program).isEmpty
            }
            guard refers else { return nil }
            return FlowIssue(
                severity: .warning,
                code: .triggerValueReference,
                message: "Action \"\(action.slug)\", field value: A trigger's threshold is worked out before any "
                    + "event exists, so it cannot refer to other values. "
                    + "Use a number, or a template without references.",
                action: action.slug,
                field: "value"
            )
        }
    }

    /// Every string containing `{{` under `value`, paired with its field path: `.key` for
    /// identifier-shaped keys (no dot at the start), `["key"]` otherwise, `[n]` for array indexes.
    private static func templateStrings(in value: JSONValue, at path: String) -> [(String, String)] {
        stringLeaves(in: value, at: path).filter { Template.containsExpression($0.1) }
    }

    /// Every string leaf under `value` with its field path, in the order ``templateStrings(in:at:)`` uses.
    static func stringLeaves(in value: JSONValue, at path: String) -> [(String, String)] {
        switch value {
        case let .string(text):
            [(path, text)]
        case let .array(elements):
            elements.indices.flatMap { stringLeaves(in: elements[$0], at: path + "[\($0)]") }
        case let .object(members):
            members.keys.sorted().flatMap { key in
                let step = if ASCII.isIdentifier(key) {
                    path.isEmpty ? key : "." + key
                } else {
                    "[" + JSONValue.quote(key) + "]"
                }
                return stringLeaves(in: members[key] ?? .null, at: path + step)
            }
        case .null, .bool, .number:
            []
        }
    }

    /// The ``FlowIssue/Code`` for a template finding (ADR 0022 §6). `unknownPath` cannot occur here —
    /// `Flow.validate()` passes no shapes — but maps to `unresolvedReference` for completeness.
    private static func code(for kind: TemplateIssue.Kind) -> FlowIssue.Code {
        switch kind {
        case .syntax: .templateSyntax
        case .offPathReference: .offPathReference
        case .unresolvedRoot, .unknownPath: .unresolvedReference
        }
    }

    // MARK: - Context

    /// The findings that depend on ``FlowValidationContext``: solar schedules without a location,
    /// credentials that do not exist, `send_to_flow` targets that are not in the Flow's home, devices of another
    /// home and webhook paths another Flow uses (ADR 0041 §3, §4).
    private func contextIssues(_ context: FlowValidationContext) -> [FlowIssue] {
        guard context.isKnown else { return [] }
        var issues: [FlowIssue] = []
        let foreignDevices = foreignDeviceFields(context.deviceHomes)
        for action in actions {
            if !context.hasLocation, action.type == .schedule,
               let mode = action.config["mode"]?.stringValue, mode == "sunrise" || mode == "sunset"
            {
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .locationRequired,
                    message: "Action \"\(action.slug)\" runs at \(mode) but no location is set. "
                        + "Set one in Settings › General.",
                    action: action.slug,
                    field: "mode"
                ))
            }
            issues += credentialIssues(action, known: context.credentialNames)
            if action.type == .sendToFlow,
               let target = action.config["target_flow"]?.stringValue,
               !target.isEmpty, target != slug.rawValue, !context.flowSlugs.contains(where: { $0.rawValue == target })
            {
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .unknownFlow,
                    message: "Action \"\(action.slug)\" sends to \"\(target)\", which is not a Flow in "
                        + (homeID == nil ? "this library." : "this Flow's home."),
                    action: action.slug,
                    field: "target_flow"
                ))
            }
            for field in foreignDevices[action.slug] ?? [] {
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .deviceInOtherHome,
                    message: "Action \"\(action.slug)\", field \(field): a device is in another home than this Flow's. "
                        + "It still works; pick a device in this Flow's home to fix it.",
                    action: action.slug,
                    field: field
                ))
            }
            if action.type == .webhook, let path = action.config["path"]?.stringValue, !path.isEmpty,
               context.webhookPaths.contains(path)
            {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .webhookPathTaken,
                    message: "Action \"\(action.slug)\": another Flow already uses the webhook path \"\(path)\". "
                        + "Paths are shared by every home; choose another one.",
                    action: action.slug,
                    field: "path"
                ))
            }
        }
        return issues
    }

    /// The fields (in `device_id`, `device_ids` order) of each action that name a device whose known home is not
    /// the Flow's. Empty for a Flow with no home (ADR 0041 §4: today's meaning) and for unknown devices.
    private func foreignDeviceFields(_ deviceHomes: [String: HomeID]) -> [Slug: [String]] {
        guard let homeID, !deviceHomes.isEmpty else { return [:] }
        var fields: [Slug: [String]] = [:]
        for use in deviceUses {
            guard let home = deviceHomes[use.deviceID], home != homeID,
                  !(fields[use.action] ?? []).contains(use.field) else { continue }
            fields[use.action, default: []].append(use.field)
        }
        return fields
    }

    private func credentialIssues(_ action: Action, known: Set<String>) -> [FlowIssue] {
        var issues: [FlowIssue] = []
        var reported: Set<String> = []
        func report(_ name: String, field: String, range: SourceRange?) {
            guard !known.contains(name), reported.insert(field + "\u{0}" + name).inserted else { return }
            issues.append(FlowIssue(
                severity: .warning,
                code: .unknownCredential,
                message: "Action \"\(action.slug)\", field \(field): no credential named \"\(name)\".",
                action: action.slug,
                field: field,
                range: range
            ))
        }
        if action.type == .webhook, let secret = action.config["secret"]?.stringValue, !secret.isEmpty {
            report(secret, field: "secret", range: nil)
        }
        for (field, text) in Flow.stringLeaves(in: .object(action.config), at: "") where !field.isEmpty {
            for reference in CredentialReferenceScanner.references(in: text) {
                report(reference.name, field: field, range: reference.range)
            }
        }
        return issues
    }

    // MARK: - Configs

    /// Every structural config problem, as `invalid_config` errors in action order (PRD §7, §8).
    private func configIssues() -> [FlowIssue] {
        actions.flatMap { action in
            ActionConfigs.issues(for: action).map { issue in
                FlowIssue(
                    severity: .error,
                    code: .invalidConfig,
                    message: "Action \"\(action.slug)\", field \(issue.field): \(issue.message)",
                    action: action.slug,
                    field: issue.field
                )
            }
        }
    }

    // MARK: - Edges

    private func edgeIssues(_ graph: FlowGraph) -> [FlowIssue] {
        var issues: [FlowIssue] = []
        var seen: Set<Edge> = []
        for edge in edges {
            issues += endpointIssues(edge, graph)
            if !seen.insert(edge).inserted {
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .duplicateEdge,
                    message: "The connection \"\(edge.from)\" → \"\(edge.to)\" is declared more than once.",
                    action: edge.from,
                    edge: edge
                ))
            }
        }
        return issues
    }

    private func endpointIssues(_ edge: Edge, _ graph: FlowGraph) -> [FlowIssue] {
        var issues: [FlowIssue] = []
        if edge.from == edge.to {
            issues.append(FlowIssue(
                severity: .error,
                code: .selfEdge,
                message: "Action \"\(edge.from)\" is connected to itself.",
                action: edge.from,
                edge: edge
            ))
        }
        if let source = graph.action(edge.from) {
            if !source.type.accepts(outputPort: edge.port) {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .edgeFromInvalidPort,
                    message: "\(source.type.label) \"\(edge.from)\" has no \"\(edge.port.rawValue)\" output port.",
                    action: edge.from,
                    edge: edge
                ))
            }
        } else {
            issues.append(FlowIssue(
                severity: .error,
                code: .edgeFromUnknownAction,
                message: "A connection leaves \"\(edge.from)\", which is not in this Flow.",
                action: edge.from,
                edge: edge
            ))
        }
        if let target = graph.action(edge.to) {
            if target.isTrigger {
                issues.append(FlowIssue(
                    severity: .error,
                    code: .edgeIntoTrigger,
                    message: "Trigger \"\(edge.to)\" has no input port.",
                    action: edge.to,
                    edge: edge
                ))
            }
        } else {
            issues.append(FlowIssue(
                severity: .error,
                code: .edgeToUnknownAction,
                message: "A connection arrives at \"\(edge.to)\", which is not in this Flow.",
                action: edge.to,
                edge: edge
            ))
        }
        return issues
    }

    // MARK: - Graph

    private func graphIssues(_ graph: FlowGraph) -> [FlowIssue] {
        var issues: [FlowIssue] = []
        // With no trigger every action is unreachable; `noTrigger` already says so once.
        let reachable = graph.reachableFromTriggers
        for action in actions where !graph.triggers.isEmpty && !reachable.contains(action.slug) {
            issues.append(FlowIssue(
                severity: .warning,
                code: .unreachableAction,
                message: "Action \"\(action.slug)\" cannot be reached from any trigger.",
                action: action.slug
            ))
        }
        for cycle in graph.cycles() {
            let names = cycle.map(\.rawValue).joined(separator: " → ")
            issues.append(FlowIssue(
                severity: .warning,
                code: .cycle,
                message: "The Flow loops: \(names) → \(cycle.first?.rawValue ?? "").",
                action: cycle.first
            ))
        }
        return issues
    }
}
