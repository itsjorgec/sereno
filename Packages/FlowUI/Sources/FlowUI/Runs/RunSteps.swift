// RunSteps — the Steps pane's rows in graph order, the D-22 auto-selection, and what the Event pane shows for a
// step (DESIGN §9 "Steps pane", "Event pane").

import FlowEngine
import Foundation

/// The Event pane's tabs (DESIGN §9).
public enum RunEventTab: String, CaseIterable, Sendable, Hashable {
    case input
    case output
    case error

    public var title: String {
        switch self {
        case .input: "Input"
        case .output: "Output"
        case .error: "Error"
        }
    }
}

/// One row of the Steps pane: an execution with the name and slug the Flow has now.
public struct RunStep: Identifiable, Sendable, Hashable {
    public var execution: ActionExecution
    /// The action's current slug (the recorded one when the action was deleted).
    public var slug: Slug
    /// The action's current name (the recorded slug when the action was deleted).
    public var name: String
    /// "attempt N" when the action ran more than once from the same arrival (`on_error: retry`).
    public var attemptLabel: String?
    /// The slug whose output this step received (the parent step), for `{{ slug.path }}` copies on Input.
    public var inputSlug: String

    public var id: ExecutionID {
        execution.id
    }

    /// The step's name with its attempt, as the row shows it.
    public var title: String {
        attemptLabel.map { "\(name) · \($0)" } ?? name
    }
}

public enum RunSteps {
    /// The Flow's actions in graph order: breadth-first from the triggers (in action order, edges in
    /// declaration order), then everything unreachable top-to-bottom, left-to-right (as mockup 03 does).
    public static func graphOrder(_ flow: Flow) -> [Slug] {
        var order = flow.actions.filter(\.isTrigger).map(\.slug)
        var seen = Set(order)
        var index = 0
        while index < order.count {
            let current = order[index]
            index += 1
            for edge in flow.edges where edge.from == current && seen.insert(edge.to).inserted {
                order.append(edge.to)
            }
        }
        let rest = flow.actions.filter { !seen.contains($0.slug) }.sorted {
            ($0.position.y, $0.position.x) < ($1.position.y, $1.position.x)
        }
        return order + rest.map(\.slug)
    }

    /// The run's executions as Steps rows: by the action's place in graph order, then in the order they ran
    /// (fan-in arrivals and retries stay together); actions deleted since the run come last.
    public static func steps(_ executions: [ActionExecution], flow: Flow?) -> [RunStep] {
        let resolver = flow.map(SlugResolver.init(flow:))
        let rank = Dictionary(
            (flow.map(graphOrder) ?? []).enumerated().map { ($1, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let ordered = RunPathHighlighter.chronological(executions)
        let byID = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let retried = Set(ordered.filter { $0.attempt > 1 }.map(\.actionID))
        func slug(_ execution: ActionExecution) -> Slug {
            resolver?.slug(of: execution) ?? execution.actionSlug
        }
        let ranked = ordered.enumerated().map { offset, execution in
            let current = slug(execution)
            let parentSlug = execution.parentExecutionID.flatMap { byID[$0] }.map { slug($0).rawValue }
            let step = RunStep(
                execution: execution,
                slug: current,
                name: flow?.action(current)?.name ?? execution.actionSlug.rawValue,
                attemptLabel: retried.contains(execution.actionID) ? "attempt \(execution.attempt)" : nil,
                inputSlug: parentSlug ?? "trigger"
            )
            return RankedStep(rank: rank[current] ?? Int.max, offset: offset, step: step)
        }
        return ranked.sorted { ($0.rank, $0.offset) < ($1.rank, $1.offset) }.map(\.step)
    }

    private struct RankedStep {
        var rank: Int
        var offset: Int
        var step: RunStep
    }

    /// D-22: the step to select when a run is selected — the failed step (Error tab), else the aborted step,
    /// else the running step, else the last executed step (Output tab). Within each, the latest one.
    public static func mostRelevant(_ executions: [ActionExecution]) -> (id: ExecutionID, tab: RunEventTab)? {
        let ordered = RunPathHighlighter.chronological(executions)
        if let failed = ordered.last(where: { $0.status == .failed }) {
            return (failed.id, .error)
        }
        for status in [ExecutionStatus.cancelled, .waiting, .running] {
            if let match = ordered.last(where: { $0.status == status }) {
                return (match.id, .output)
            }
        }
        return ordered.last.map { ($0.id, .output) }
    }

    /// The JSON a tab shows for `execution`; `nil` when there is nothing (no output yet, no error).
    public static func value(of execution: ActionExecution, tab: RunEventTab) -> JSONValue? {
        switch tab {
        case .input: execution.input
        case .output: execution.output
        case .error: execution.error?.event
        }
    }

    /// The empty-tab message (mockup 03).
    public static func emptyText(of execution: ActionExecution, tab: RunEventTab) -> String {
        switch tab {
        case .input: "No input recorded."
        case .error: "No error for this execution."
        case .output:
            switch execution.status {
            case .running: "Running…"
            case .waiting: "Waiting for an answer…"
            case .failed: "No output: this step failed."
            case .cancelled: "No output: this step was cancelled."
            case .succeeded: "No output."
            }
        }
    }
}
