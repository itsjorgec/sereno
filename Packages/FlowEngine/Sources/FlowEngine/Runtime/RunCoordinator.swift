// RunCoordinator — the entry point trigger sources and Send to Flow start runs through (ADR 0023 §4, §5).

import Foundation

/// How a run ended, and what it returns to a Send to Flow `wait` caller (PRD §7.2 A8; ADR 0023 §4).
public struct RunOutcome: Sendable, Hashable {
    /// The final run record (`succeeded`, `failed` or `aborted`).
    public var run: Run
    /// The output of the Flow's `return_action` execution (the last completion when it ran more than once),
    /// or of the last completed execution when the Flow marks none; `nil` when there is no such output
    /// (PRD §7.2 A8, ADR 0023 §4).
    public var returnValue: JSONValue?

    public init(run: Run, returnValue: JSONValue?) {
        self.run = run
        self.returnValue = returnValue
    }
}

/// Owns one ``FlowRunner`` per Flow and the global ``RunLimiter``, starts runs, and tracks their outcomes
/// (PRD §5.2, ADR 0023 §4).
///
/// Trigger sources call ``start(flow:trigger:event:)``; the Send to Flow executor calls
/// ``startChild(flowSlug:payload:parent:mode:)``. When the `executors` passed to `init` have none for
/// `send_to_flow`, every run gets the built-in ``SendToFlowExecutor`` bound to this coordinator; it is
/// attached per run rather than stored, so the coordinator and its executor never form a retain cycle.
public actor RunCoordinator {
    private struct Lineage {
        let flowID: FlowID
        let parentRunID: RunID?
        /// Whether the parent is blocked on this run (Send to Flow `wait`), so its Flow is busy until it ends.
        let awaitedByParent: Bool
    }

    /// How many completed outcomes ``outcome(of:)`` / ``completion(of:)`` remember; the oldest completed run is
    /// forgotten first. Queued and running runs are never evicted. Run history lives in the `RunStore`.
    public static let maxRetainedOutcomes = 512

    private let flows: any FlowProvider
    private let executors: ActionExecutors
    private let services: RunServices
    private var runners: [FlowID: FlowRunner] = [:]
    private var runnerOfRun: [RunID: FlowID] = [:]
    private var lineage: [RunID: Lineage] = [:]
    private var outcomes: [RunID: RunOutcome] = [:]
    /// Completed run ids, oldest first, for evicting ``outcomes`` beyond ``maxRetainedOutcomes``.
    private var completedOrder: [RunID] = []
    private var waiters: [RunID: [CheckedContinuation<RunOutcome?, Never>]] = [:]

    public init(
        flows: any FlowProvider,
        executors: ActionExecutors,
        store: any RunStore,
        environment: any RunEnvironment,
        clock: any SchedulerClock,
        maxConcurrentRuns: Int = 8
    ) {
        self.flows = flows
        self.executors = executors
        services = RunServices(
            store: store,
            environment: environment,
            clock: clock,
            limiter: RunLimiter(slots: maxConcurrentRuns)
        )
    }

    // MARK: - Starting runs

    /// Enqueues a run of `flow` from `trigger` with `event` as the trigger's output and returns its id at once
    /// (ADR 0023 §5). Runs of one Flow execute one at a time in arrival order (§4).
    public func start(flow: Flow, trigger: Action, event: JSONValue) async throws -> RunID {
        await enqueue(RunJob(flow: flow, triggers: [trigger], event: event, triggerActionID: trigger.id))
    }

    /// Starts a run and waits for it to end.
    public func run(flow: Flow, trigger: Action, event: JSONValue) async throws -> RunOutcome {
        let id = try await start(flow: flow, trigger: trigger, event: event)
        guard let outcome = await completion(of: id) else {
            throw ActionError(code: ActionError.RunnerCode.cancelled, message: "The run was lost.")
        }
        return outcome
    }

    /// Starts a Send to Flow child run (PRD §7.2 A8; ADR 0006; ADR 0023 §4). The payload becomes the trigger
    /// event of every enabled trigger of the target. Throws `ActionError` with `flow_depth_exceeded` past
    /// ``Run/maxDepth``, `flow_not_found`, `flow_cycle` for a `wait` into a Flow already blocked further up the
    /// chain of waiting runs (itself included), and `flow_no_trigger`.
    public func startChild(
        flowSlug: String,
        payload: JSONValue,
        parent: Run,
        mode: SendToFlowConfig.Mode
    ) async throws -> RunID {
        let depth = parent.depth + 1
        guard depth <= Run.maxDepth else {
            throw ActionError(
                code: ActionError.RunnerCode.flowDepthExceeded,
                message: "Send to Flow is nested deeper than \(Run.maxDepth) levels."
            )
        }
        guard let slug = Slug(rawValue: flowSlug), let target = try await flows.flow(slug: slug) else {
            throw ActionError(code: ActionError.RunnerCode.flowNotFound, message: "No Flow has the slug \(flowSlug).")
        }
        if mode == .wait {
            try checkWaitCycle(target: target, parent: parent)
        }
        let triggers = target.actions.filter { $0.isTrigger && $0.enabled }
        guard !triggers.isEmpty else {
            throw ActionError(
                code: ActionError.RunnerCode.flowNoTrigger,
                message: "The Flow \(target.slug) has no enabled trigger to receive the payload."
            )
        }
        let job = RunJob(
            flow: target,
            triggers: triggers,
            event: payload,
            parentRunID: parent.id,
            depth: depth,
            awaitedByParent: mode == .wait
        )
        return await enqueue(job)
    }

    /// Waits for a Send to Flow `wait` child (ADR 0023 §4): releases the caller's limiter slot while it
    /// waits, cancels the child when the waiting task is cancelled (timeout or run cancellation), and takes a
    /// slot back before returning.
    func waitForChild(_ id: RunID) async -> RunOutcome? {
        await services.limiter.release()
        let outcome = await withTaskCancellationHandler {
            await completion(of: id)
        } onCancel: {
            Task { await self.cancel(id) }
        }
        await services.limiter.reacquire()
        return outcome
    }

    // MARK: - Observing and cancelling

    /// The outcome of a finished run; `nil` while it is queued or running, when the id is unknown, or once the
    /// outcome has been evicted (``maxRetainedOutcomes``).
    public func outcome(of id: RunID) -> RunOutcome? {
        outcomes[id]
    }

    /// Waits until the run ends and returns its outcome; `nil` at once for an id this coordinator never
    /// started or whose outcome was evicted (``maxRetainedOutcomes``).
    public func completion(of id: RunID) async -> RunOutcome? {
        if let outcome = outcomes[id] {
            return outcome
        }
        guard runnerOfRun[id] != nil else { return nil }
        return await withCheckedContinuation { waiters[id, default: []].append($0) }
    }

    /// Cancels a queued or running run: its task tree is cancelled, its running execution is recorded
    /// `cancelled`, and the run ends `aborted` with error `cancelled` (ADR 0023 §4). Unknown or finished runs
    /// are ignored.
    public func cancel(_ id: RunID) async {
        guard let flowID = runnerOfRun[id], let runner = runners[flowID] else { return }
        await runner.cancel(id)
    }

    /// Cancels every queued and running run — the app's shutdown path (ADR 0023 §4).
    public func cancelAll() async {
        for id in Array(runnerOfRun.keys) {
            await cancel(id)
        }
    }

    /// Slots of the global limiter currently held, for diagnostics and tests.
    var runningCount: Int {
        get async { await services.limiter.inUse }
    }

    /// Runs queued for a limiter slot, for diagnostics and tests.
    var waitingForSlotCount: Int {
        get async { await services.limiter.waiting }
    }

    // MARK: - Internals

    private func enqueue(_ job: RunJob) async -> RunID {
        var job = job
        job.executors = executors
        if job.executors[.sendToFlow] == nil {
            job.executors.register(SendToFlowExecutor(coordinator: self), for: .sendToFlow)
        }
        runnerOfRun[job.runID] = job.flow.id
        lineage[job.runID] = Lineage(
            flowID: job.flow.id,
            parentRunID: job.parentRunID,
            awaitedByParent: job.awaitedByParent
        )
        await runner(for: job.flow.id).enqueue(job)
        return job.runID
    }

    private func runner(for flowID: FlowID) -> FlowRunner {
        if let runner = runners[flowID] {
            return runner
        }
        let runner = FlowRunner(services: services) { [weak self] outcome in
            await self?.didFinish(outcome)
        }
        runners[flowID] = runner
        return runner
    }

    private func didFinish(_ outcome: RunOutcome) {
        let id = outcome.run.id
        outcomes[id] = outcome
        completedOrder.append(id)
        if completedOrder.count > Self.maxRetainedOutcomes {
            outcomes[completedOrder.removeFirst()] = nil
        }
        runnerOfRun[id] = nil
        lineage[id] = nil
        for waiter in waiters.removeValue(forKey: id) ?? [] {
            waiter.resume(returning: outcome)
        }
    }

    /// ADR 0006 run-time cycle stop: the target may not be the caller's Flow (self-wait) nor any Flow blocked
    /// above it in the chain of `wait` calls, since its runner is busy until the chain unwinds.
    private func checkWaitCycle(target: Flow, parent: Run) throws(ActionError) {
        if target.id == parent.flowID {
            throw ActionError(
                code: ActionError.RunnerCode.flowCycle,
                message: "A Flow cannot wait for itself (\(target.slug))."
            )
        }
        var cursor = lineage[parent.id]
        while let link = cursor, link.awaitedByParent, let parentID = link.parentRunID {
            cursor = lineage[parentID]
            if cursor?.flowID == target.id {
                throw ActionError(
                    code: ActionError.RunnerCode.flowCycle,
                    message: "Waiting for \(target.slug) would loop: it is already waiting further up the call chain."
                )
            }
        }
    }
}
