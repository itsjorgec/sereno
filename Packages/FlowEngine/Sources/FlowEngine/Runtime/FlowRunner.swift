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
    func cancel(_ id: RunID) async {
        if let current, current.id == id {
            current.task.cancel()
            return
        }
        guard let index = queue.firstIndex(where: { $0.runID == id }) else { return }
        let job = queue.remove(at: index)
        await onFinish(RunExecution.abortBeforeStart(job, services: services))
    }

    private func drain() async {
        while !queue.isEmpty {
            let job = queue.removeFirst()
            let services = services
            let task = Task {
                var execution = RunExecution(job: job, services: services)
                return await execution.perform()
            }
            current = (job.runID, task)
            let outcome = await task.value
            current = nil
            await onFinish(outcome)
        }
        draining = false
    }
}
