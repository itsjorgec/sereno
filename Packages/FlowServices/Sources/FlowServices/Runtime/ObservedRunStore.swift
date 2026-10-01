// ObservedRunStore — the RunStore AppRuntime hands the runner: forwards to FlowStore, counts failures, and
// tracks running runs and the last run (ADR 0026 §6; PLAN "RunStore write failures are swallowed").

import FlowEngine
import Foundation

/// Wraps the real store (`RunRepository` in the app) without changing it (ADR 0026 §6). Every write is
/// forwarded; one that throws is counted in ``writeFailures``, reported as ``RuntimeEvent/storeWriteFailed``
/// and rethrown (the runner then ignores it, ADR 0023 §6). Run bookkeeping — the running set and the last
/// run — is updated before forwarding, so a failing store never hides a run from the diagnostics.
///
/// Writes run in their own task, shielded from the calling run's cancellation: a cancelled run records its
/// `cancelled` execution and `aborted` run from inside its cancelled task, and GRDB's async `write` refuses to
/// start in a cancelled task (`CancellationError`), which would leave the run `running` in history until the
/// next launch's `app_restart` sweep.
public actor ObservedRunStore: RunStore {
    private let base: any RunStore
    private let flowSlug: @Sendable (FlowID) async -> String
    private let onEvent: (@Sendable (RuntimeEvent) -> Void)?

    public private(set) var writeFailures = 0
    public private(set) var lastRun: LastRun?
    private var running: [RunID: FlowID] = [:]
    private var slugs: [RunID: String] = [:]

    /// - Parameters:
    ///   - base: the store every write goes to.
    ///   - flowSlug: the slug of a Flow id, for event lines (the runtime's registered Flows).
    ///   - onEvent: receives every run start/finish, execution finish and write failure.
    public init(
        base: any RunStore,
        flowSlug: @escaping @Sendable (FlowID) async -> String,
        onEvent: (@Sendable (RuntimeEvent) -> Void)? = nil
    ) {
        self.base = base
        self.flowSlug = flowSlug
        self.onEvent = onEvent
    }

    /// The runs started and not yet finished.
    public var runningRunIDs: [RunID] {
        Array(running.keys)
    }

    public func recordRunStarted(_ run: Run) async throws {
        let slug = await flowSlug(run.flowID)
        running[run.id] = run.flowID
        slugs[run.id] = slug
        lastRun = LastRun(runID: run.id, status: run.status, at: run.startedAt)
        onEvent?(.runStarted(run, flowSlug: slug))
        try await forward("recordRunStarted") { try await $0.recordRunStarted(run) }
    }

    public func recordRunFinished(_ run: Run) async throws {
        running[run.id] = nil
        let slug = await slug(of: run)
        slugs[run.id] = nil
        lastRun = LastRun(runID: run.id, status: run.status, at: run.finishedAt ?? run.startedAt)
        onEvent?(.runFinished(run, flowSlug: slug))
        try await forward("recordRunFinished") { try await $0.recordRunFinished(run) }
    }

    public func recordExecutionStarted(_ execution: ActionExecution) async throws {
        onEvent?(.executionStarted(execution, flowSlug: slugs[execution.runID] ?? "?"))
        try await forward("recordExecutionStarted") { try await $0.recordExecutionStarted(execution) }
    }

    public func recordExecutionFinished(_ execution: ActionExecution) async throws {
        onEvent?(.executionFinished(execution, flowSlug: slugs[execution.runID] ?? "?"))
        try await forward("recordExecutionFinished") { try await $0.recordExecutionFinished(execution) }
    }

    private func slug(of run: Run) async -> String {
        if let known = slugs[run.id] {
            return known
        }
        return await flowSlug(run.flowID)
    }

    private func forward(
        _ operation: String,
        _ write: @escaping @Sendable (any RunStore) async throws -> Void
    ) async throws {
        let base = base
        do {
            try await Task { try await write(base) }.value
        } catch {
            writeFailures += 1
            onEvent?(.storeWriteFailed(operation: operation, message: String(describing: error)))
            throw error
        }
    }
}
