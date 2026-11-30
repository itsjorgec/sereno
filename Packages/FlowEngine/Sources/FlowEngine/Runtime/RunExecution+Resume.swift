// RunExecution+Resume — completing a `waiting` run's stored tree (ADR 0040 §3 "Resume").

import Foundation

/// What a resumed job carries: the stored run and executions, the paused execution, and what it emits.
struct ResumePoint: Sendable {
    /// The stored run (`waiting`).
    let run: Run
    /// Every stored execution of the run, in start order.
    let executions: [ActionExecution]
    /// The `waiting` execution.
    let waitingID: ExecutionID
    /// The decision event the paused execution emits, and the port it leaves on.
    let output: JSONValue
    let port: Port
}

/// One action `visit` is called with when an execution delivers its output (disabled actions flattened).
private struct Arrival {
    let action: Action
    let port: Port
    let ancestors: Set<Slug>
}

/// One level of the paused path: a stored execution and the delivery state it hands its successors.
private struct Level {
    var execution: ActionExecution
    let action: Action
    let event: JSONValue
    let path: [String: JSONValue]
    let ancestors: Set<Slug>
}

extension RunExecution {
    /// Completes the tree (ADR 0040 §3): the waiting execution succeeds with the decision, its successors on the
    /// chosen port run, then every execution on the path back to the trigger delivers to the successors it had
    /// not reached when the run paused, in edge order, depth first. Because the walk is depth first and the
    /// whole run pauses, those are exactly the targets with no execution yet: nothing that succeeded runs
    /// again. Disabled actions, `on_error: continue` and an error branch under `stop` replay as the walk had
    /// them.
    mutating func resumeTree(_ point: ResumePoint) async {
        guard var levels = levels(of: point) else {
            let error = RunError(
                code: ActionError.RunnerCode.resumeFailed,
                message: "The paused run no longer matches its Flow and cannot resume."
            )
            failure = error
            // The paused execution ends with the run, so no `waiting` row outlives a finished run.
            if var waiting = point.executions.first(where: { $0.id == point.waitingID }) {
                waiting.status = .failed
                waiting.finishedAt = await services.clock.now
                waiting.error = RunError(code: error.code, message: error.message, action: waiting.actionSlug)
                try? await services.store.recordExecutionFinished(waiting)
            }
            return
        }
        for execution in point.executions where execution.status == .succeeded {
            completed(execution.actionSlug, output: execution.output ?? .null)
        }
        var waiting = levels[levels.count - 1].execution
        waiting.status = .succeeded
        waiting.output = point.output
        waiting.finishedAt = await services.clock.now
        try? await services.store.recordExecutionFinished(waiting)
        levels[levels.count - 1].execution = waiting
        completed(waiting.actionSlug, output: point.output)

        let last = levels[levels.count - 1]
        var path = last.path
        path[last.action.slug.rawValue] = point.output
        await deliver(
            from: last.action,
            ports: [point.port],
            Delivery(parent: waiting.id, port: point.port, event: point.output, path: path, ancestors: last.ancestors)
        )
        for index in stride(from: levels.count - 2, through: 0, by: -1) {
            await continueLevel(levels[index], after: levels[index + 1].execution, point.executions)
        }
    }

    /// Records the waiting execution of a resumed job `cancelled` when the job is dropped before it starts.
    mutating func cancelWaitingExecution(_ point: ResumePoint, at now: Date) async {
        guard var waiting = point.executions.first(where: { $0.id == point.waitingID }) else { return }
        waiting.status = .cancelled
        waiting.finishedAt = now
        waiting.error = RunError(
            code: job.cancelReason?.rawValue ?? ActionError.RunnerCode.cancelled,
            message: job.cancelReason?.message ?? "The run was cancelled.",
            action: waiting.actionSlug
        )
        try? await services.store.recordExecutionFinished(waiting)
    }

    // MARK: - The paused path

    /// The executions from the trigger to the waiting one, with the delivery state each saw; `nil` when the
    /// stored tree does not fit the Flow snapshot.
    private func levels(of point: ResumePoint) -> [Level]? {
        let byID = Dictionary(point.executions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard var cursor = byID[point.waitingID] else { return nil }
        var chain = [cursor]
        while let parentID = cursor.parentExecutionID {
            guard let parent = byID[parentID], chain.count <= point.executions.count else { return nil }
            chain.append(parent)
            cursor = parent
        }
        chain.reverse()
        guard let root = chain.first, let trigger = action(root), trigger.isTrigger else { return nil }
        var levels = [Level(
            execution: root,
            action: trigger,
            event: root.output ?? .null,
            path: [trigger.slug.rawValue: root.output ?? .null],
            ancestors: [trigger.slug]
        )]
        for child in chain.dropFirst() {
            let parent = levels[levels.count - 1]
            guard let arrival = arrival(of: child, under: parent, point.executions),
                  let action = action(child) else { return nil }
            let event = Self.routedEvent(child)
            var path = parent.path
            path[action.slug.rawValue] = event
            levels.append(Level(
                execution: child,
                action: action,
                event: event,
                path: path,
                ancestors: arrival.ancestors.union([action.slug])
            ))
        }
        return levels
    }

    /// Visits what `level` had not reached when the run paused under `child`, then, for a failed execution
    /// under `stop`, fails the run as the walk would have after its error branch.
    private mutating func continueLevel(
        _ level: Level,
        after child: ActionExecution,
        _ executions: [ActionExecution]
    ) async {
        let all = arrivals(of: level, toward: child)
        guard let index = matchIndex(of: child, in: all, under: level.execution, executions) else { return }
        for arrival in all[(index + 1)...] {
            await visit(arrival.action, Delivery(
                parent: level.execution.id,
                port: arrival.port,
                event: level.event,
                path: level.path,
                ancestors: arrival.ancestors
            ))
        }
        if level.execution.status == .failed, level.action.onError != .continue, failure == nil, !cancelled,
           suspension == nil, let error = level.execution.error
        {
            failure = error
        }
    }

    private func arrival(of child: ActionExecution, under level: Level, _ executions: [ActionExecution]) -> Arrival? {
        let all = arrivals(of: level, toward: child)
        return matchIndex(of: child, in: all, under: level.execution, executions).map { all[$0] }
    }

    /// The position of `child`'s visit among `arrivals`: the k-th arrival at its action on its port, where k
    /// counts the earlier visits of that action from the same parent and port (duplicate edges, diamonds of
    /// disabled actions).
    private func matchIndex(
        of child: ActionExecution,
        in arrivals: [Arrival],
        under parent: ActionExecution,
        _ executions: [ActionExecution]
    ) -> Int? {
        guard let position = executions.firstIndex(where: { $0.id == child.id }) else { return nil }
        let earlierVisits = executions[..<position].count {
            $0.parentExecutionID == parent.id && $0.actionID == child.actionID && $0.port == child.port
                && $0.attempt == 1
        }
        let occurrence = child.attempt == 1 ? earlierVisits : earlierVisits - 1
        let matches = arrivals.indices.filter {
            arrivals[$0].action.id == child.actionID && arrivals[$0].port == child.port
        }
        return matches.indices.contains(occurrence) ? matches[occurrence] : nil
    }

    /// Every `visit` the walk makes when `level` delivers, in order: per port group, each edge's target, with
    /// disabled targets replaced by what they pass their event to (ADR 0023 §1 rules in `RunExecution`).
    private func arrivals(of level: Level, toward child: ActionExecution) -> [Arrival] {
        var result: [Arrival] = []
        for group in portGroups(of: level, toward: child) {
            for edge in graph.outgoingEdges(from: level.action.slug) where group.contains(edge.port) {
                guard let target = graph.action(edge.to) else { continue }
                collect(target, port: edge.port, ancestors: level.ancestors, into: &result)
            }
        }
        return result
    }

    private func collect(_ target: Action, port: Port, ancestors: Set<Slug>, into result: inout [Arrival]) {
        guard !target.enabled, !ancestors.contains(target.slug) else {
            result.append(Arrival(action: target, port: port, ancestors: ancestors))
            return
        }
        let passed = ancestors.union([target.slug])
        for edge in graph.outgoingEdges(from: target.slug) where target.type.outputPorts.contains(edge.port) {
            guard let next = graph.action(edge.to) else { continue }
            collect(next, port: port, ancestors: passed, into: &result)
        }
    }

    /// The ports a stored execution delivered on, one `deliver` call per group (`RunExecution.route`). A
    /// succeeded execution's port is not stored on it; the path child it reached was delivered through it.
    private func portGroups(of level: Level, toward child: ActionExecution) -> [[Port]] {
        if level.action.isTrigger {
            return [[.default]]
        }
        if level.execution.status == .failed {
            return level.action.onError == .continue ? [[.error], [.default]] : [[.error]]
        }
        return [[child.port ?? .default]]
    }

    /// The event a stored execution handed its successors: its output, or the error event.
    private static func routedEvent(_ execution: ActionExecution) -> JSONValue {
        execution.status == .failed ? execution.error?.event ?? .null : execution.output ?? .null
    }

    private func action(_ execution: ActionExecution) -> Action? {
        job.flow.actions.first { $0.id == execution.actionID }
    }
}
