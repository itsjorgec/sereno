// RunExecution — the depth-first walk of one run's event tree (PRD §6, §6.1; ADR 0023 §1–§3, §6).

import Foundation

/// What arrives at an action: the event, the execution it came from, and the executed path so far
/// (ADR 0023 §1–§2).
struct Delivery: Sendable {
    /// The execution whose output this is (a disabled action passes its own parent's through).
    let parent: ExecutionID
    /// The port of `parent` the event left on.
    let port: Port
    let event: JSONValue
    /// `slug → output` for every execution from the trigger to `parent` (ADR 0023 §2).
    let path: [String: JSONValue]
    /// Every action on the path, disabled ones included, for the run-time cycle stop (PRD §7.2 A8).
    let ancestors: Set<Slug>
}

/// How one attempt of one action ended (ADR 0023 §3).
enum AttemptResult: Sendable {
    case succeeded(output: JSONValue, port: Port)
    /// The executor posted an Approval: the run pauses `waiting` (ADR 0040 §3).
    case suspended(ApprovalHandle)
    case failed(RunError)
    /// The run was cancelled while the attempt ran.
    case cancelled
}

/// Executes one run: records it, walks the event tree depth-first in edge declaration order with siblings
/// in sequence, and returns the outcome (ADR 0023 §1).
///
/// Rules the ADR leaves to the runner:
/// - **Disabled actions** (`enabled == false`) get no execution row: the event they receive passes straight
///   to their successors on every non-error output port (both branches of a disabled Condition), with the
///   upstream execution as parent — the mockup's meaning of "disabled" (DESIGN §3). Their slug stays out of
///   the context, so references to it read `null`.
/// - **`stop`** (and exhausted retries) ends the run `failed`: the error event is delivered on the `error`
///   port first, then no further execution starts anywhere in the run (PRD §7 "abort the Run").
/// - **Graph cycles** are a run-time hard stop (PRD §7.2 A8): reaching an action already on the path fails
///   the run with `flow_cycle` without executing it again.
/// - **Store failures** do not stop automation: a `RunStore` call that throws is ignored (the store owns its
///   own error reporting, ADR 0023 §6).
/// - **Suspension** (ADR 0040 §3): an Approval that returns `.suspended` pauses the whole run; no further
///   execution starts, the run is recorded `waiting` and its task ends, which gives the limiter slot back. A
///   job with a ``ResumePoint`` completes the stored tree instead of starting fresh (`RunExecution+Resume`).
struct RunExecution {
    let job: RunJob
    let services: RunServices
    let graph: FlowGraph
    private(set) var run: Run
    var credentials: JSONValue = [:]
    var failure: RunError?
    var cancelled = false
    /// Set when an Approval suspended the run (ADR 0040 §3).
    var suspension: ApprovalHandle?
    private var lastCompleted: JSONValue?
    private var returned: JSONValue?

    init(job: RunJob, services: RunServices) {
        self.job = job
        self.services = services
        graph = job.flow.graph
        if let point = job.resume {
            run = point.run
            return
        }
        run = Run(
            id: job.runID,
            flowID: job.flow.id,
            flowVersion: job.flow.version,
            triggerActionID: job.triggerActionID,
            startedAt: .distantPast,
            parentRunID: job.parentRunID,
            depth: job.depth
        )
    }

    var halted: Bool {
        failure != nil || cancelled || suspension != nil
    }

    // MARK: - Run

    /// Takes a limiter slot, executes the run and gives the slot back. A run cancelled while waiting for a
    /// slot ends `aborted` without executing anything, with `cancelReason()`'s code when it gives one.
    mutating func perform(
        cancelReason: @Sendable () async -> WaitingRunCancellation? = { nil }
    ) async -> RunOutcome {
        do {
            try await services.limiter.acquire()
        } catch {
            var job = job
            job.cancelReason = await cancelReason()
            return await Self.abortBeforeStart(job, services: services)
        }
        let outcome = await execute()
        await services.limiter.release()
        return outcome
    }

    /// Records a run that was cancelled before it executed anything as `aborted` / `cancelled`.
    static func abortBeforeStart(_ job: RunJob, services: RunServices) async -> RunOutcome {
        var execution = RunExecution(job: job, services: services)
        let now = await services.clock.now
        if let point = job.resume {
            await execution.cancelWaitingExecution(point, at: now)
        } else {
            execution.run.startedAt = now
            try? await services.store.recordRunStarted(execution.run)
        }
        execution.cancelled = true
        return await execution.finish()
    }

    private mutating func execute() async -> RunOutcome {
        if job.resume != nil {
            run.status = .running
            run.finishedAt = nil
            run.error = nil
            try? await services.store.recordRunResumed(run)
        } else {
            run.startedAt = await services.clock.now
            try? await services.store.recordRunStarted(run)
        }
        let names = await services.environment.credentialNames()
        let nonce = CredentialPlaceholder.makeNonce()
        credentials = .object(Dictionary(
            names.map { ($0, CredentialPlaceholder.placeholder(for: $0, nonce: nonce)) },
            uniquingKeysWith: { first, _ in first }
        ))
        if let point = job.resume {
            await resumeTree(point)
        }
        for trigger in job.triggers where !halted {
            await runTrigger(trigger)
        }
        return await finish()
    }

    mutating func finish() async -> RunOutcome {
        if suspension != nil {
            // Suspension wins over a cancellation noticed afterwards: the question is posted and its pending
            // row written, and stopping the app is exactly what a waiting run survives (ADR 0040 §3).
            run.status = .waiting
            run.finishedAt = nil
            run.error = nil
            try? await services.store.recordRunWaiting(run)
            return RunOutcome(run: run, returnValue: nil)
        }
        run.finishedAt = await services.clock.now
        if cancelled {
            run.status = .aborted
            run.error = job.cancelReason.map { RunError(code: $0.rawValue, message: $0.message) }
                ?? RunError(code: ActionError.RunnerCode.cancelled, message: "The run was cancelled.")
        } else if let failure {
            run.status = .failed
            run.error = failure
        } else {
            run.status = .succeeded
        }
        try? await services.store.recordRunFinished(run)
        let returnValue = job.flow.returnAction == nil ? lastCompleted : returned
        return RunOutcome(run: run, returnValue: returnValue)
    }

    // MARK: - Tree walk

    /// The synthetic, already-succeeded execution of a trigger whose output is the trigger event
    /// (ADR 0023 §4), then its subtree.
    private mutating func runTrigger(_ trigger: Action) async {
        let now = await services.clock.now
        var execution = ActionExecution(
            runID: run.id,
            actionID: trigger.id,
            actionSlug: trigger.slug,
            actionType: trigger.type,
            input: job.event,
            startedAt: now
        )
        try? await services.store.recordExecutionStarted(execution)
        execution.status = .succeeded
        execution.output = job.event
        execution.finishedAt = now
        try? await services.store.recordExecutionFinished(execution)
        completed(trigger.slug, output: job.event)
        let delivery = Delivery(
            parent: execution.id,
            port: .default,
            event: job.event,
            path: [trigger.slug.rawValue: job.event],
            ancestors: [trigger.slug]
        )
        await deliver(from: trigger, ports: [.default], delivery)
    }

    /// Visits every target of `action`'s edges on `ports`, in declaration order, with `delivery`.
    mutating func deliver(from action: Action, ports: [Port], _ delivery: Delivery) async {
        for edge in graph.outgoingEdges(from: action.slug) where ports.contains(edge.port) {
            guard let target = graph.action(edge.to) else { continue }
            await visit(target, delivery)
        }
    }

    mutating func visit(_ action: Action, _ delivery: Delivery) async {
        if Task.isCancelled {
            cancelled = true
        }
        guard !halted else { return }
        guard !delivery.ancestors.contains(action.slug) else {
            failure = RunError(
                code: ActionError.RunnerCode.flowCycle,
                message: "The Flow loops back to \(action.slug) at run time.",
                action: action.slug
            )
            return
        }
        var ancestors = delivery.ancestors
        ancestors.insert(action.slug)
        guard action.enabled else {
            let passed = Delivery(
                parent: delivery.parent,
                port: delivery.port,
                event: delivery.event,
                path: delivery.path,
                ancestors: ancestors
            )
            await deliver(from: action, ports: action.type.outputPorts, passed)
            return
        }
        let (executionID, result) = await runAttempts(action, delivery)
        await route(action, executionID: executionID, result: result, delivery: delivery, ancestors: ancestors)
    }

    /// Delivers an execution's outcome (ADR 0023 §3): the output on its chosen port, or the error event on
    /// `error` — and on `default` too under `continue`; `stop` and exhausted retries fail the run.
    private mutating func route(
        _ action: Action,
        executionID: ExecutionID,
        result: AttemptResult,
        delivery: Delivery,
        ancestors: Set<Slug>
    ) async {
        func next(_ port: Port, _ event: JSONValue) -> Delivery {
            var path = delivery.path
            path[action.slug.rawValue] = event
            return Delivery(parent: executionID, port: port, event: event, path: path, ancestors: ancestors)
        }
        switch result {
        case let .succeeded(output, port):
            completed(action.slug, output: output)
            await deliver(from: action, ports: [port], next(port, output))
        case let .suspended(handle):
            suspension = handle
        case let .failed(error):
            await deliver(from: action, ports: [.error], next(.error, error.event))
            if action.onError == .continue {
                await deliver(from: action, ports: [.default], next(.default, error.event))
            } else if failure == nil, !cancelled {
                failure = error
            }
        case .cancelled:
            cancelled = true
        }
    }

    mutating func completed(_ slug: Slug, output: JSONValue) {
        lastCompleted = output
        if job.flow.returnAction == slug {
            returned = output
        }
    }
}
