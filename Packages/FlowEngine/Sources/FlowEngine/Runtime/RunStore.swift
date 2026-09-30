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
    /// An execution ended; `status`, `output`/`error` and `finishedAt` are final.
    func recordExecutionFinished(_ execution: ActionExecution) async throws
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
}
