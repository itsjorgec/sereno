// Flow validation — the edit-time and save-time checks (PRD §7.2 A8, §11.6, DESIGN §5, §8, D-02).

public extension Flow {
    /// Every problem found in the Flow, deterministic in order: Flow-level findings first, then one
    /// pass over the actions in declaration order, then one over the edges, then reachability and
    /// cycles (PRD §7.2 A8, DESIGN §5, §8).
    ///
    /// An empty result means the Flow is well formed. Errors block; warnings are advisory —
    /// notably a cycle, which PRD §7.2 A8 makes a save-time warning and a run-time hard stop.
    func validate() -> [FlowIssue] {
        let flowGraph = graph
        return flowIssues() + actionIssues() + edgeIssues(flowGraph) + graphIssues(flowGraph)
    }

    // MARK: - Flow level

    private func flowIssues() -> [FlowIssue] {
        var issues: [FlowIssue] = []
        if !Slug.isValid(slug.rawValue) {
            issues.append(FlowIssue(
                severity: .error,
                code: .invalidFlowSlug,
                message: "Flow slug \"\(slug.rawValue)\" is not [a-z][a-z0-9_]*."
            ))
        }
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
        let reachable = graph.reachableFromTriggers
        for action in actions where !reachable.contains(action.slug) {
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
