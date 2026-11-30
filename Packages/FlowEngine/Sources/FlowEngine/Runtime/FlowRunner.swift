// FlowRunner — one actor per Flow, serialising that Flow's runs (PRD §5.2–5.3; ADR 0017, ADR 0023 §4).

import Foundation

/// The dependencies every run shares (ADR 0023 §2–§6).
struct RunServices: Sendable {
    let store: any RunStore
    let environment: any RunEnvironment
    let clock: any SchedulerClock
    let limiter: RunLimiter
}

/// One queued run: what ``RunCoordinator`` hands a ``FlowRunner`` (ADR 0023 §4).
struct RunJob: Sendable {
    var runID = RunID()
    let flow: Flow
    /// The trigger actions that each get a synthetic, already-succeeded execution whose output is `event`:
    /// the firing trigger, or every enabled trigger of a Send to Flow target (ADR 0023 §4).
    let triggers: [Action]
    let event: JSONValue
    var triggerActionID: ActionID?
    var parentRunID: RunID?
    var depth = 0
    /// The parent run waits for this one (Send to Flow `wait`).
    var awaitedByParent = false
    /// The coordinator's executors plus its built-in Send to Flow executor; set when enqueued.
    var executors = ActionExecutors()
    /// Set when the job resumes a `waiting` run instead of starting one (ADR 0040 §3); `triggers` then holds
    /// only the triggers that had not run yet.
    var resume: ResumePoint?
    /// Why a resumed job was dropped from the queue by ``RunCoordinator/cancelWaiting(_:reason:executionID:)``;
    /// the run ends `aborted` with this code instead of `cancelled` (ADR 0040 §3).
    var cancelReason: WaitingRunCancellation?
}

/// Runs one Flow's jobs one at a time, in arrival order (PRD §5.2, ADR 0023 §4).
///
/// The first enqueue starts a drain task that takes jobs off the queue; each run executes in its own task so
/// ``cancel(_:)`` can cancel its task tree, and the outcome is handed back through `onFinish` before the next
/// job starts. Created lazily by ``RunCoordinator``, one per Flow.
actor FlowRunner {
    typealias Finish = @Sendable (RunOutcome) async -> Void

    private let services: RunServices
    private let onFinish: Finish
    private var queue: [RunJob] = []
    private var current: (id: RunID, task: Task<RunOutcome, Never>)?
    private var draining = false
    /// The reason a cancel gave for the running job, read if it is still waiting for a limiter slot.
    private var currentCancelReason: WaitingRunCancellation?

    init(services: RunServices, onFinish: @escaping Finish) {
        self.services = services
        self.onFinish = onFinish
    }

    /// Appends a job; it runs after every job enqueued before it.
    func enqueue(_ job: RunJob) {
        queue.append(job)
        guard !draining else { return }
        draining = true
        Task { await self.drain() }
    }

    /// Cancels the running job's task tree, or drops a queued job and records it `aborted` (ADR 0023 §4).
    /// `reason` (a resumed job cancelled through `cancelWaiting`, ADR 0040 §3) is the run's code when the job
    /// has not started executing: still queued, or waiting for a limiter slot.
    func cancel(_ id: RunID, reason: WaitingRunCancellation? = nil) async {
        if let current, current.id == id {
            currentCancelReason = reason
            current.task.cancel()
            return
        }
        guard let index = queue.firstIndex(where: { $0.runID == id }) else { return }
        var job = queue.remove(at: index)
        job.cancelReason = reason
        await onFinish(RunExecution.abortBeforeStart(job, services: services))
    }

    private func drain() async {
        while !queue.isEmpty {
            let job = queue.removeFirst()
            let services = services
            let task = Task {
                var execution = RunExecution(job: job, services: services)
                return await execution.perform { await self.currentCancelReason }
            }
            current = (job.runID, task)
            let outcome = await task.value
            current = nil
            currentCancelReason = nil
            await onFinish(outcome)
        }
        draining = false
    }
}
