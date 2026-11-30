// RunStore — where the runner writes run history (PRD §9.1; ADR 0023 §6).

import Foundation

/// The sink the runner records into: `FlowStore` implements it over SQLite, `InMemoryRunStore` serves tests
/// (ADR 0023 §6). Every call is awaited by the runner before it proceeds, so a store must be quick; batching
/// and retention are the store's business.
public protocol RunStore: Sendable {
    /// A run began; `run.status` is `.running`.
    func recordRunStarted(_ run: Run) async throws
    /// A run ended; `run.status`, `finishedAt` and `error` are final.
    func recordRunFinished(_ run: Run) async throws
    /// An execution began; `execution.status` is `.running`.
    func recordExecutionStarted(_ execution: ActionExecution) async throws
    /// An execution ended; `status`, `output`/`error` and `finishedAt` are final. Also records the two status
    /// changes of an Approval (ADR 0040 §3): to `waiting` (`finishedAt` `nil`) and, on resume, from `waiting`
    /// to `succeeded` or `cancelled`. A store upserts by `execution.id`.
    func recordExecutionFinished(_ execution: ActionExecution) async throws
    /// A run paused at an Approval; `run.status` is `.waiting` and `finishedAt` is `nil` (ADR 0040 §3).
    func recordRunWaiting(_ run: Run) async throws
    /// A `waiting` run resumed; `run.status` is `.running` again and `startedAt` is unchanged (ADR 0040 §3).
    func recordRunResumed(_ run: Run) async throws
    /// The run and every execution row of it, executions in start order — what resuming or cancelling a
    /// `waiting` run reads (ADR 0040 §3). `nil` for an unknown run.
    func loadRunTree(_ id: RunID) async throws -> RunTree?
}

/// One run and its executions as stored (ADR 0040 §3 "Resume").
public struct RunTree: Sendable, Hashable {
    public var run: Run
    /// In start order.
    public var executions: [ActionExecution]

    public init(run: Run, executions: [ActionExecution]) {
        self.run = run
        self.executions = executions
    }
}

public extension RunStore {
    /// Defaults to ``recordRunFinished(_:)``, which a store implements as an upsert of the run row.
    func recordRunWaiting(_ run: Run) async throws {
        try await recordRunFinished(run)
    }

    /// Defaults to ``recordRunFinished(_:)``, which a store implements as an upsert of the run row.
    func recordRunResumed(_ run: Run) async throws {
        try await recordRunFinished(run)
    }

    /// Defaults to `nil`: a store that cannot load a tree cannot resume a run.
    func loadRunTree(_: RunID) async throws -> RunTree? {
        nil
    }
}

/// A `RunStore` that keeps everything in memory, in arrival order — for tests and for "Test this action"
/// (D-24: test results are never saved as history).
public actor InMemoryRunStore: RunStore {
    public private(set) var runs: [Run] = []
    public private(set) var executions: [ActionExecution] = []

    public init() {}

    public func recordRunStarted(_ run: Run) {
        runs.append(run)
    }

    public func recordRunFinished(_ run: Run) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) {
            runs[index] = run
        } else {
            runs.append(run)
        }
    }

    public func recordExecutionStarted(_ execution: ActionExecution) {
        executions.append(execution)
    }

    public func recordExecutionFinished(_ execution: ActionExecution) {
        if let index = executions.firstIndex(where: { $0.id == execution.id }) {
            executions[index] = execution
        } else {
            executions.append(execution)
        }
    }

    /// The executions of one run in start order.
    public func executions(of runID: RunID) -> [ActionExecution] {
        executions.filter { $0.runID == runID }
    }

    public func run(_ id: RunID) -> Run? {
        runs.first { $0.id == id }
    }

    public func recordRunWaiting(_ run: Run) {
        recordRunFinished(run)
    }

    public func recordRunResumed(_ run: Run) {
        recordRunFinished(run)
    }

    public func loadRunTree(_ id: RunID) -> RunTree? {
        run(id).map { RunTree(run: $0, executions: executions(of: id)) }
    }
}
