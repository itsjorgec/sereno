// RunExecution+Attempt — one action's attempts: context, timeout, error mapping, retry (ADR 0023 §2–§3).

import Foundation

extension RunExecution {
    /// Runs every attempt `on_error` allows (ADR 0023 §3): one, or `retry.count` more with `fixed` (1 s) or
    /// `exponential` (1, 2, 4 … s, capped at 60 s) backoff slept on the injected clock. Each attempt is its
    /// own execution row. Returns the last attempt's execution id and result.
    mutating func runAttempts(_ action: Action, _ delivery: Delivery) async -> (ExecutionID, AttemptResult) {
        let policy = action.onError
        var attempt = 1
        while true {
            let (executionID, result) = await runOnce(action, delivery, attempt: attempt)
            guard case .failed = result, case let .retry(count, backoff) = policy, attempt <= count else {
                return (executionID, result)
            }
            do {
                let now = await services.clock.now
                try await services.clock.sleep(until: now.addingTimeInterval(Self.backoff(backoff, after: attempt)))
            } catch {
                return (executionID, .cancelled)
            }
            attempt += 1
        }
    }

    /// Seconds to wait after failed attempt `attempt` (1-based) before the next one (ADR 0023 §3).
    static func backoff(_ backoff: OnErrorPolicy.Backoff, after attempt: Int) -> TimeInterval {
        switch backoff {
        case .fixed:
            1
        case .exponential:
            min(60, pow(2, Double(min(attempt, 7) - 1)))
        }
    }

    /// One attempt: records the execution's start, assembles the context, runs the executor under the
    /// action's timeout and records the finish (ADR 0023 §2–§3, §6).
    private func runOnce(_ action: Action, _ delivery: Delivery, attempt: Int) async -> (ExecutionID, AttemptResult) {
        let started = await services.clock.now
        var execution = ActionExecution(
            runID: run.id,
            actionID: action.id,
            actionSlug: action.slug,
            actionType: action.type,
            parentExecutionID: delivery.parent,
            port: delivery.port,
            input: delivery.event,
            startedAt: started,
            attempt: attempt
        )
        try? await services.store.recordExecutionStarted(execution)
        let input = await ExecutionInput(
            flow: job.flow,
            action: action,
            event: delivery.event,
            context: context(path: delivery.path, now: started),
            run: run,
            attempt: attempt,
            executionID: execution.id
        )
        let result = await self.attempt(action, input, started: started)
        execution.finishedAt = await services.clock.now
        switch result {
        case let .succeeded(output, _):
            execution.status = .succeeded
            execution.output = output
        case .suspended:
            execution.status = .waiting
            execution.finishedAt = nil
        case let .failed(error):
            execution.status = .failed
            execution.error = error
        case .cancelled:
            execution.status = .cancelled
            execution.error = RunError(
                code: ActionError.RunnerCode.cancelled,
                message: "The run was cancelled.",
                action: action.slug
            )
        }
        try? await services.store.recordExecutionFinished(execution)
        return (execution.id, result)
    }

    /// The PRD §6.1 context of an execution starting at `now` (ADR 0023 §2): path outputs by slug, then the
    /// roots `trigger`, `flow` (with `home` and `home_id`, `null` for a Flow with no home, ADR 0041 §5), `now`,
    /// `env` (sunrise and sunset at the Flow's home, ADR 0041 open question 1) and `credentials` (placeholders only),
    /// which win over a slug of the same name.
    func context(path: [String: JSONValue], now: Date) async -> [String: JSONValue] {
        var context = path
        context["trigger"] = job.event
        var homeName: String?
        if let home = job.flow.homeID {
            homeName = await services.environment.homeName(of: home)
        }
        context["flow"] = [
            "name": .string(job.flow.name),
            "slug": .string(job.flow.slug.rawValue),
            "home": homeName.map(JSONValue.string) ?? .null,
            "home_id": job.flow.homeID.map { .string($0.rawValue) } ?? .null,
            "run_id": .string(run.id.description),
            "started_at": .string(RunTime.iso(run.startedAt)),
        ]
        context["now"] = .string(RunTime.iso(now))
        context["env"] = await services.environment.environment(at: now, home: job.flow.homeID)
        context["credentials"] = credentials
        return context
    }

    /// Runs the executor under the action's `timeout_seconds` (default 30 s), racing it against a sleep on
    /// the injected clock; the loser is cancelled (ADR 0023 §3). An executor that returns a result keeps it
    /// even when the run was cancelled meanwhile; the walk notices the cancellation before the next execution.
    ///
    /// Delay and Run Command are exempt (`ActionType.boundsOwnTime`): Delay's `duration` / `until` is its own
    /// bound (PRD §7.2 A5) and Run Command's executor enforces the header `timeout` lowered by the step's
    /// `timeout_seconds` (ADR 0042 §6), so they run with no timeout race; run cancellation still reaches them.
    private func attempt(_ action: Action, _ input: ExecutionInput, started: Date) async -> AttemptResult {
        guard let executor = job.executors[action.type] else {
            return .failed(RunError(
                code: ActionError.RunnerCode.executorUnavailable,
                message: "No executor is available for \(action.type.label) actions.",
                action: action.slug
            ))
        }
        let seconds = action.timeoutSeconds > 0 ? action.timeoutSeconds : Action.defaultTimeoutSeconds
        let deadline = action.type.boundsOwnTime ? nil : started.addingTimeInterval(seconds)
        do {
            guard let result = try await Self.race(executor, input, deadline: deadline, clock: services.clock) else {
                if let explaining = executor as? any TimeoutExplaining,
                   let error = await explaining.timeoutError(for: input)
                {
                    return .failed(RunError(code: error.code, message: error.message, action: action.slug))
                }
                return .failed(RunError(
                    code: ActionError.RunnerCode.timeout,
                    message: "The action did not finish within \(RunTime.seconds(seconds)).",
                    action: action.slug
                ))
            }
            switch result {
            case let .completed(output, port):
                return .succeeded(output: output, port: port)
            case let .suspended(handle):
                guard action.type == .approval else {
                    return .failed(RunError(
                        code: ActionError.RunnerCode.executorFailed,
                        message: "Only an Approval can pause a run; the \(action.type.label) executor tried to.",
                        action: action.slug
                    ))
                }
                return .suspended(handle)
            }
        } catch {
            return Task.isCancelled ? .cancelled : .failed(Self.runError(error, action: action.slug))
        }
    }

    /// The executor's result, or `nil` when `deadline` passes first; with no deadline the executor simply
    /// runs in the caller's task (ADR 0023 §3).
    private static func race(
        _ executor: any ActionExecutor,
        _ input: ExecutionInput,
        deadline: Date?,
        clock: any SchedulerClock
    ) async throws -> ExecutionResult? {
        guard let deadline else {
            return try await executor.execute(input)
        }
        return try await withThrowingTaskGroup(of: ExecutionResult?.self, returning: ExecutionResult?.self) { group in
            group.addTask { try await executor.execute(input) }
            group.addTask {
                try await clock.sleep(until: deadline)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return nil }
            return first
        }
    }

    /// Maps what an executor threw to the error event body (ADR 0023 §3): `ActionError` keeps its code,
    /// `TemplateError` is `template_error` with its position, `CancellationError` is `cancelled`.
    static func runError(_ error: any Error, action: Slug) -> RunError {
        switch error {
        case let error as ActionError:
            RunError(code: error.code, message: error.message, action: action, details: error.details)
        case let error as TemplateError:
            RunError(
                code: ActionError.RunnerCode.templateError,
                message: "\(error.message) (at \(error.range.start)–\(error.range.end))",
                action: action
            )
        case is CancellationError:
            RunError(code: ActionError.RunnerCode.cancelled, message: "The action was cancelled.", action: action)
        default:
            RunError(
                code: ActionError.RunnerCode.executorFailed,
                message: "The executor failed with \(type(of: error)).",
                action: action
            )
        }
    }
}

/// An executor that can say why its attempt timed out better than the generic `timeout` (ADR 0040 §3: a Send
/// to Flow `wait` whose child paused at an Approval fails with `flow_failed`).
protocol TimeoutExplaining: Sendable {
    /// The error to report instead of `timeout`, or `nil` to keep `timeout`.
    func timeoutError(for input: ExecutionInput) async -> ActionError?
}

/// Time formatting shared by the runner and the executors (PRD §6.1 `now`, ADR 0023 §2).
enum RunTime {
    /// ISO-8601 in UTC without fractional seconds (`2026-09-30T18:30:00Z`).
    static func iso(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle())
    }

    /// `30 s`, `1.5 s`.
    static func seconds(_ value: TimeInterval) -> String {
        value == value.rounded() && value < 1e15 ? "\(Int(value)) s" : "\(value) s"
    }
}
