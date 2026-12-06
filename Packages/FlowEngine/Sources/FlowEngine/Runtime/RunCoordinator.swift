// RunCoordinator — the entry point trigger sources and Send to Flow start runs through (ADR 0023 §4, §5).

import Foundation

/// How a run ended, and what it returns to a Send to Flow `wait` caller (PRD §7.2 A8; ADR 0023 §4).
public struct RunOutcome: Sendable, Hashable {
    /// The final run record (`succeeded`, `failed` or `aborted`), or `waiting` for the outcome a paused run
    /// hands its runner (ADR 0040 §3); ``RunCoordinator/completion(of:)`` never returns a `waiting` one.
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
/// ``startChild(flowSlug:payload:caller:mode:)``. When the `executors` passed to `init` have none for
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
    private var waiters: [RunID: [(token: Int, continuation: CheckedContinuation<RunOutcome?, Never>)]] = [:]
    private var nextWaiterToken = 0
    /// Send to Flow `wait`s that gave up (timeout or cancellation) on a child that paused (ADR 0040 §3).
    private var abandonedWaits: Set<Int> = []
    /// Runs this coordinator saw pause, with their lineage. After a relaunch the store is the only record.
    private var waitingRuns: [RunID: Lineage] = [:]
    /// Waiting runs being resumed or cancelled right now, so two answers cannot both act.
    private var claimed: Set<RunID> = []
    /// Parent run → the child its latest Send to Flow `wait` started, and the execution that started it (ADR 0040
    /// §3: `flow_failed` at the timeout when that child is paused). Keyed by execution as well as parent so an
    /// earlier paused child never explains a later wait's timeout, even one that fires before the later wait has
    /// started its own child.
    private var awaitedChildOf: [RunID: (execution: ExecutionID, child: RunID)] = [:]
    /// Resumes and cancels that arrived while their run was still executing (an answer faster than the pause).
    private var settleWaiters: [RunID: [CheckedContinuation<Void, Never>]] = [:]
    /// Resumed runs enqueued and not yet paused again or ended: a cancel of one goes to its runner.
    private var resuming: Set<RunID> = []
    /// `cancelWaiting` callers waiting for a claim on their run to be released.
    private var releaseWaiters: [RunID: [CheckedContinuation<Void, Never>]] = [:]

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
    /// ``Run/maxDepth``, `flow_not_found` (no Flow with that slug in the caller's home: a call never crosses
    /// homes, ADR 0041 §3), `flow_cycle` for a `wait` into a Flow already blocked further up the chain of waiting
    /// runs (itself included), and `flow_no_trigger`. `caller` is the Send to Flow attempt asking: its run is the
    /// parent, its Flow's home the one searched, and its execution the one ``pausedChild(of:execution:)`` matches.
    public func startChild(
        flowSlug: String,
        payload: JSONValue,
        caller: ExecutionInput,
        mode: SendToFlowConfig.Mode
    ) async throws -> RunID {
        let parent = caller.run
        let depth = parent.depth + 1
        guard depth <= Run.maxDepth else {
            throw ActionError(
                code: ActionError.RunnerCode.flowDepthExceeded,
                message: "Send to Flow is nested deeper than \(Run.maxDepth) levels."
            )
        }
        guard let slug = Slug(rawValue: flowSlug),
              let target = try await flows.flow(slug: slug, in: caller.flow.homeID)
        else {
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
        let child = await enqueue(job)
        if mode == .wait {
            awaitedChildOf[parent.id] = (caller.executionID, child)
        }
        return child
    }

    /// Waits for a Send to Flow `wait` child (ADR 0023 §4): releases the caller's limiter slot while it
    /// waits, cancels the child when the waiting task is cancelled (timeout or run cancellation), and takes a
    /// slot back before returning.
    ///
    /// A child that pauses at an Approval keeps the caller waiting; when the caller gives up (its timeout),
    /// the child is left `waiting` and the wait returns `nil` (ADR 0040 §3).
    func waitForChild(_ id: RunID) async -> RunOutcome? {
        await services.limiter.release()
        let token = makeWaiterToken()
        let outcome = await withTaskCancellationHandler {
            await completion(of: id, token: token)
        } onCancel: {
            Task { await self.abandonWait(on: id, token: token) }
        }
        await services.limiter.reacquire()
        return outcome
    }

    /// The child that `execution` of `parent` started with a `wait` and that paused at an Approval, if any. A
    /// child started by another execution (an earlier step, or an earlier attempt of this one) never counts.
    func pausedChild(of parent: RunID, execution: ExecutionID) -> RunID? {
        guard let awaited = awaitedChildOf[parent], awaited.execution == execution,
              waitingRuns[awaited.child] != nil
        else { return nil }
        return awaited.child
    }

    // MARK: - Observing and cancelling

    /// The outcome of a finished run; `nil` while it is queued or running, when the id is unknown, or once the
    /// outcome has been evicted (``maxRetainedOutcomes``).
    public func outcome(of id: RunID) -> RunOutcome? {
        outcomes[id]
    }

    /// Waits until the run ends and returns its outcome; `nil` at once for an id this coordinator never
    /// started or whose outcome was evicted (``maxRetainedOutcomes``).
    ///
    /// A run that pauses at an Approval has not ended: the wait continues until it resumes and ends, or is
    /// cancelled (ADR 0040 §3), as long as this coordinator saw it pause.
    public func completion(of id: RunID) async -> RunOutcome? {
        await completion(of: id, token: makeWaiterToken())
    }

    private func completion(of id: RunID, token: Int) async -> RunOutcome? {
        if let outcome = outcomes[id] {
            abandonedWaits.remove(token)
            return outcome
        }
        guard runnerOfRun[id] != nil || waitingRuns[id] != nil else { return nil }
        if waitingRuns[id] != nil, abandonedWaits.remove(token) != nil {
            return nil
        }
        return await withCheckedContinuation { waiters[id, default: []].append((token, $0)) }
    }

    private func makeWaiterToken() -> Int {
        defer { nextWaiterToken += 1 }
        return nextWaiterToken
    }

    /// A `wait` caller gave up: a running child is cancelled as before (ADR 0023 §4); a paused one keeps its
    /// question open and only this caller stops waiting.
    private func abandonWait(on id: RunID, token: Int) async {
        abandonedWaits.insert(token)
        if waitingRuns[id] != nil {
            releaseAbandonedWaiters(of: id)
        } else {
            await cancel(id)
        }
    }

    private func releaseAbandonedWaiters(of id: RunID) {
        guard var list = waiters[id] else { return }
        let released = list.filter { abandonedWaits.contains($0.token) }
        list.removeAll { abandonedWaits.contains($0.token) }
        waiters[id] = list.isEmpty ? nil : list
        for waiter in released {
            abandonedWaits.remove(waiter.token)
            waiter.continuation.resume(returning: nil)
        }
    }

    /// Cancels a queued or running run: its task tree is cancelled, its running execution is recorded
    /// `cancelled`, and the run ends `aborted` with error `cancelled` (ADR 0023 §4). Unknown, finished and
    /// `waiting` runs are ignored: a waiting run is cancelled through ``cancelWaiting(_:reason:executionID:)``, which
    /// its
    /// pending approval goes with (ADR 0040 §3).
    public func cancel(_ id: RunID) async {
        guard let flowID = runnerOfRun[id], let runner = runners[flowID] else { return }
        await runner.cancel(id)
    }

    /// Cancels every queued and running run — the app's shutdown path (ADR 0023 §4). `waiting` runs are left
    /// alone: stopping the app is exactly what they survive (ADR 0040 §3).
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
        if outcome.run.status == .waiting {
            didPause(id)
            return
        }
        conclude(outcome)
    }

    /// Claims a waiting run for one resume or cancel. A run still executing (an answer that arrived before the
    /// pause was recorded, or a resumed run that has not paused or ended yet) is waited for first; throws
    /// `run_not_waiting` when the run is already claimed.
    func claim(_ id: RunID) async throws(ActionError) {
        while runnerOfRun[id] != nil {
            await withCheckedContinuation { settleWaiters[id, default: []].append($0) }
        }
        guard !claimed.contains(id) else {
            throw ActionError(
                code: ActionError.RunnerCode.runNotWaiting,
                message: "The run is not waiting for an approval."
            )
        }
        claimed.insert(id)
    }

    func release(_ id: RunID) {
        claimed.remove(id)
        for waiter in releaseWaiters.removeValue(forKey: id) ?? [] {
            waiter.resume()
        }
    }

    /// Cancels a resumed run through its runner (ADR 0040 §3): a job still queued is dropped and ends `aborted`
    /// with `reason`'s code; a started one is cancelled like any running run. Waits for it to settle and returns
    /// its outcome, or `nil` when it paused again (it is then cancelled through the waiting path).
    func cancelResumed(_ id: RunID, reason: WaitingRunCancellation) async -> RunOutcome? {
        while claimed.contains(id) {
            await withCheckedContinuation { releaseWaiters[id, default: []].append($0) }
        }
        guard resuming.contains(id), let flowID = runnerOfRun[id], let runner = runners[flowID] else { return nil }
        await runner.cancel(id, reason: reason)
        while runnerOfRun[id] != nil {
            await withCheckedContinuation { settleWaiters[id, default: []].append($0) }
        }
        return outcomes[id]
    }

    /// The parent a paused run's lineage names when the parent `wait`s for it.
    func pausedParent(of id: RunID) -> RunID? {
        guard let link = waitingRuns[id], link.awaitedByParent else { return nil }
        return link.parentRunID
    }

    /// Enqueues a resumed job; the run is no longer known as paused.
    func enqueueResumed(_ job: RunJob) async {
        waitingRuns[job.runID] = nil
        _ = await enqueue(job)
        resuming.insert(job.runID)
    }

    /// Records the end of a waiting run that ended without resuming.
    func finishWaiting(_ outcome: RunOutcome) {
        conclude(outcome)
    }

    private func settled(_ id: RunID) {
        for waiter in settleWaiters.removeValue(forKey: id) ?? [] {
            waiter.resume()
        }
    }

    private func didPause(_ id: RunID) {
        runnerOfRun[id] = nil
        resuming.remove(id)
        defer { settled(id) }
        guard let link = lineage.removeValue(forKey: id) else { return }
        waitingRuns[id] = link
        releaseAbandonedWaiters(of: id)
    }

    private func conclude(_ outcome: RunOutcome) {
        let id = outcome.run.id
        waitingRuns[id] = nil
        resuming.remove(id)
        awaitedChildOf[id] = nil
        outcomes[id] = outcome
        completedOrder.append(id)
        if completedOrder.count > Self.maxRetainedOutcomes {
            outcomes[completedOrder.removeFirst()] = nil
        }
        runnerOfRun[id] = nil
        lineage[id] = nil
        settled(id)
        for waiter in waiters.removeValue(forKey: id) ?? [] {
            abandonedWaits.remove(waiter.token)
            waiter.continuation.resume(returning: outcome)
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

// MARK: - Waiting runs (ADR 0040 §3)

public extension RunCoordinator {
    /// Resumes a `waiting` run with an Approval's decision (ADR 0040 §3 "Resume") and returns its id at once.
    ///
    /// Rebuilds the run from the store and the Flow snapshot at `Run.flowVersion`, marks the waiting execution
    /// `succeeded` with ``ApprovalDecision/event`` on the port the decision picks (`on_timeout` for a timeout),
    /// then completes the tree under the ordinary runner: a limiter slot first, behind the Flow's other runs.
    /// The context of each new execution is rebuilt from stored outputs; `now` is the resume instant and
    /// `credentials` get a fresh nonce. When the snapshot is gone the run ends `aborted` with `flow_deleted`
    /// (or `resume_failed` when the Flow exists but the paused action does not).
    ///
    /// With `executionID` (the pending approval's `execution_id`), the run must be paused at that execution,
    /// so an answer to an earlier question never resumes a later one.
    ///
    /// Throws `ActionError` `run_not_waiting` for a run that is not `waiting` (at `executionID`, when given)
    /// or is already being resumed or cancelled, and whatever the store's ``RunStore/loadRunTree(_:)`` throws.
    @discardableResult
    func resume(runID id: RunID, decision: ApprovalDecision, executionID: ExecutionID? = nil) async throws -> RunID {
        try await claim(id)
        defer { release(id) }
        let (tree, waiting) = try await waitingTree(id, at: executionID)
        let run = tree.run
        guard let flow = try await flows.flow(id: run.flowID, version: run.flowVersion),
              let action = flow.actions.first(where: { $0.id == waiting.actionID })
        else {
            let deleted = await (try? flows.flow(id: run.flowID)) == nil
            let outcome = await abortWaiting(
                tree,
                waiting,
                code: deleted ? WaitingRunCancellation.flowDeleted.rawValue : ActionError.RunnerCode.resumeFailed,
                message: deleted ? WaitingRunCancellation.flowDeleted.message
                    : "The paused action is not in the Flow version the run started with."
            )
            finishWaiting(outcome)
            return id
        }
        let point = ResumePoint(
            run: run,
            executions: tree.executions,
            waitingID: waiting.id,
            output: decision.event,
            port: decision.port(onTimeout: ApprovalConfig.onTimeout(in: action.config))
        )
        let root = Self.root(of: waiting, in: tree.executions)
        var remaining: [Action] = []
        if run.triggerActionID == nil {
            let triggers = flow.actions.filter { $0.isTrigger && $0.enabled }
            if let index = triggers.firstIndex(where: { $0.id == root?.actionID }) {
                remaining = Array(triggers[(index + 1)...])
            }
        }
        var job = RunJob(
            flow: flow,
            triggers: remaining,
            event: root?.output ?? .null,
            triggerActionID: run.triggerActionID,
            parentRunID: run.parentRunID,
            depth: run.depth,
            awaitedByParent: pausedParent(of: id) != nil
        )
        job.runID = id
        job.resume = point
        await enqueueResumed(job)
        return id
    }

    /// Cancels a `waiting` run (ADR 0040 §3): its waiting execution becomes `cancelled` and the run ends
    /// `aborted` with `reason`'s code (`cancelled`, `flow_disabled`, `flow_deleted`). Works after a relaunch:
    /// the store is the record. A run already answered whose resumed job is still queued is dropped with the
    /// same code; one whose resumed job has started is cancelled like any running run (`cancelled`). Throws
    /// `run_not_waiting` as ``resume(runID:decision:executionID:)`` does.
    @discardableResult
    func cancelWaiting(
        _ id: RunID,
        reason: WaitingRunCancellation = .cancelled,
        executionID: ExecutionID? = nil
    ) async throws -> RunOutcome {
        if let outcome = await cancelResumed(id, reason: reason) {
            return outcome
        }
        try await claim(id)
        defer { release(id) }
        let (tree, waiting) = try await waitingTree(id, at: executionID)
        let outcome = await abortWaiting(tree, waiting, code: reason.rawValue, message: reason.message)
        finishWaiting(outcome)
        return outcome
    }
}

extension RunCoordinator {
    /// The trigger execution `execution` descends from.
    static func root(of execution: ActionExecution, in executions: [ActionExecution]) -> ActionExecution? {
        let byID = Dictionary(executions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var cursor = execution
        var steps = 0
        while let parent = cursor.parentExecutionID {
            guard let next = byID[parent], steps < executions.count else { return nil }
            cursor = next
            steps += 1
        }
        return cursor
    }

    private func waitingTree(_ id: RunID, at executionID: ExecutionID?) async throws -> (RunTree, ActionExecution) {
        guard let tree = try await services.store.loadRunTree(id), tree.run.status == .waiting,
              let waiting = tree.executions.last(where: { $0.status == .waiting }),
              executionID == nil || executionID == waiting.id
        else {
            throw ActionError(
                code: ActionError.RunnerCode.runNotWaiting,
                message: "The run is not waiting for an approval."
            )
        }
        return (tree, waiting)
    }

    private func abortWaiting(
        _ tree: RunTree,
        _ waiting: ActionExecution,
        code: String,
        message: String
    ) async -> RunOutcome {
        let now = await services.clock.now
        var execution = waiting
        execution.status = .cancelled
        execution.finishedAt = now
        execution.error = RunError(code: code, message: message, action: waiting.actionSlug)
        try? await services.store.recordExecutionFinished(execution)
        var run = tree.run
        run.status = .aborted
        run.finishedAt = now
        run.error = RunError(code: code, message: message)
        try? await services.store.recordRunFinished(run)
        return RunOutcome(run: run, returnValue: nil)
    }
}
