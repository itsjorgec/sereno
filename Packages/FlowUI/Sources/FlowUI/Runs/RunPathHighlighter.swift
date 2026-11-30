// RunPathHighlighter (#23) — maps a Run and its executions onto the canvas's node and edge states (DESIGN §9,
// D-23; ADR 0023 §1, §6). Pure and UIKit-free: the runs drawer calls it and hands the result to
// `AppModel.runOverlay`, which the canvas renders through `CanvasRunStyle`.

import FlowEngine
import Foundation

public enum RunPathHighlighter {
    /// The overlay for `run` drawn over `flow` (DESIGN §9, D-23):
    ///
    /// - every action that executed in this run gets a `NodeRun` (status, duration, error); when it executed
    ///   more than once (retries, fan-in), the last execution wins;
    /// - the edge each execution arrived on (its parent's action + `port` → this action) is `.onPath`; into a
    ///   failed execution `.error`; into a cancelled one `.aborted`; into the running one of a live run `.live`;
    /// - executions of other runs (Send to Flow children) are ignored, as are executions whose action no longer
    ///   exists and arrivals whose edge has since been removed.
    ///
    /// Executions are matched to the Flow by action id first (slugs are renamable, PRD §9.1), then by slug.
    /// - Parameter isLive: whether the run is still going; defaults to `run.status == .running`.
    public static func overlay(
        run: Run,
        executions: [ActionExecution],
        flow: Flow,
        isLive: Bool? = nil
    ) -> CanvasRunOverlay {
        let live = isLive ?? (run.status == .running)
        let resolver = SlugResolver(flow: flow)
        let ordered = chronological(executions.filter { $0.runID == run.id })
        let byID = Dictionary(ordered.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        var nodes: [Slug: CanvasRunOverlay.NodeRun] = [:]
        var edges: [Edge: CanvasRunOverlay.EdgeState] = [:]
        for execution in ordered {
            guard let slug = resolver.slug(of: execution) else { continue }
            nodes[slug] = CanvasRunOverlay.NodeRun(
                status: execution.status,
                durationMilliseconds: execution.status == .running ? nil : execution.durationMilliseconds,
                error: execution.error
            )
            guard let parentID = execution.parentExecutionID,
                  let parent = byID[parentID],
                  let parentSlug = resolver.slug(of: parent)
            else { continue }
            let state = edgeState(for: execution.status, isLive: live)
            for edge in arrivalPath(from: parentSlug, port: execution.port ?? .default, to: slug, in: flow) {
                edges[edge] = state
            }
        }
        return CanvasRunOverlay(runID: run.id, nodes: nodes, edges: edges, isLive: live)
    }

    /// The D-23 style of the edge an execution arrived on.
    static func edgeState(for status: ExecutionStatus, isLive: Bool) -> CanvasRunOverlay.EdgeState {
        switch status {
        case .succeeded: .onPath
        case .failed: .error
        case .cancelled: .aborted
        case .running, .waiting: isLive ? .live : .onPath
        }
    }

    /// Executions in the order they happened: start time, then attempt, then the order given (the store's
    /// `started_at, attempt, rowid`), so "last wins" means the latest attempt or arrival.
    static func chronological(_ executions: [ActionExecution]) -> [ActionExecution] {
        executions.enumerated().sorted { lhs, rhs in
            if lhs.element.startedAt != rhs.element.startedAt {
                return lhs.element.startedAt < rhs.element.startedAt
            }
            if lhs.element.attempt != rhs.element.attempt {
                return lhs.element.attempt < rhs.element.attempt
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// The edges an event travelled from `parent`'s `port` to `child`: the direct edge when the Flow has it,
    /// else a path through disabled actions (which record no execution and pass their input through on every
    /// non-error port, ADR 0023 §3), else nothing (the edge was deleted after the run, or a "Run from here"
    /// detour that only existed for that run).
    static func arrivalPath(from parent: Slug, port: FlowEngine.Port, to child: Slug, in flow: Flow) -> [Edge] {
        let direct = Edge(from: parent, port: port, to: child)
        if flow.edges.contains(direct) {
            return [direct]
        }
        let disabled = Set(flow.actions.filter { !$0.enabled }.map(\.slug))
        guard !disabled.isEmpty else { return [] }
        var queue: [(slug: Slug, path: [Edge])] = flow.edges
            .filter { $0.from == parent && $0.port == port && disabled.contains($0.to) }
            .map { ($0.to, [$0]) }
        var visited = Set(queue.map(\.slug))
        while !queue.isEmpty {
            let (slug, path) = queue.removeFirst()
            for edge in flow.edges where edge.from == slug && edge.port != .error {
                if edge.to == child {
                    return path + [edge]
                }
                if disabled.contains(edge.to), visited.insert(edge.to).inserted {
                    queue.append((edge.to, path + [edge]))
                }
            }
        }
        return []
    }
}

/// Finds the current slug of the action an execution ran (id first, the recorded slug as a fallback).
struct SlugResolver {
    private let slugByID: [ActionID: Slug]
    private let slugs: Set<Slug>

    init(flow: Flow) {
        slugByID = Dictionary(flow.actions.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        slugs = Set(flow.actions.map(\.slug))
    }

    func slug(of execution: ActionExecution) -> Slug? {
        if let slug = slugByID[execution.actionID] {
            return slug
        }
        return slugs.contains(execution.actionSlug) ? execution.actionSlug : nil
    }
}
