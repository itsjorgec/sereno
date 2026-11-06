// BoundedWaits — test waits that fail within `testWaitLimit` of wall-clock time instead of hanging the process
// (the same pattern as DeviceKitTests/Support.swift; test targets cannot share code across packages).

import FlowEngine
import Foundation
import Testing

/// How long any test wait may take before it records an issue and gives up.
let testWaitLimit: Duration = .seconds(5)

/// Waits until some task sleeps on `clock` (with exactly `deadline` when one is given), or records an issue naming
/// what was wanted and what the clock had after `timeout`.
@discardableResult
func waitForSleeper(
    on clock: ManualClock,
    deadline: Date? = nil,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation
) async -> Bool {
    let found = await withTaskGroup(of: Bool.self) { group in
        group.addTask { await clock.waitForSleeper(deadline: deadline) }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return false
        }
        let first = await group.next() ?? false
        group.cancelAll()
        return first
    }
    if !found {
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let wanted = deadline.map { "a sleeper at \(format.format($0))" } ?? "any sleeper"
        let sleepers = await clock.sleeperDeadlines.map { format.format($0) }
        let now = await format.format(clock.now)
        Issue.record(
            "Gave up after \(timeout) waiting for \(wanted) on the manual clock (now \(now)); sleepers: \(sleepers)",
            sourceLocation: sourceLocation
        )
    }
    return found
}

struct BoundedWaitTimeout: Error, CustomStringConvertible {
    let description: String
}

/// Holds the first value offered; `wait()` returns it as soon as there is one.
private actor FirstOutcome<Value: Sendable> {
    private var outcome: Value?
    private var waiter: CheckedContinuation<Value, Never>?

    func offer(_ value: Value) {
        guard outcome == nil else { return }
        outcome = value
        waiter?.resume(returning: value)
        waiter = nil
    }

    func wait() async -> Value {
        if let outcome {
            return outcome
        }
        return await withCheckedContinuation { waiter = $0 }
    }
}

/// Runs `operation` in its own task and returns its result, or records an issue and throws `BoundedWaitTimeout`
/// after `timeout` — even when `operation` ignores cancellation.
func bounded<T: Sendable>(
    _ what: String,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let first = FirstOutcome<Result<T, any Error>?>()
    let worker = Task {
        do {
            try await first.offer(.success(operation()))
        } catch {
            await first.offer(.failure(error))
        }
    }
    let timer = Task {
        do {
            try await Task.sleep(for: timeout)
        } catch {
            return
        }
        await first.offer(nil)
    }
    let outcome = await withTaskCancellationHandler {
        await first.wait()
    } onCancel: {
        timer.cancel()
        Task { await first.offer(nil) }
    }
    timer.cancel()
    guard let outcome else {
        worker.cancel()
        Issue.record("Gave up after \(timeout) waiting for \(what)", sourceLocation: sourceLocation)
        throw BoundedWaitTimeout(description: "\(what) did not finish within \(timeout)")
    }
    return try outcome.get()
}

/// `task.value`, bounded: cancels `task` and throws `BoundedWaitTimeout` when it has not finished after `timeout`.
@discardableResult
func value<T: Sendable>(
    of task: Task<T, any Error>,
    _ what: String,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws -> T {
    do {
        return try await bounded(what, timeout: timeout, sourceLocation: sourceLocation) { try await task.value }
    } catch let error as BoundedWaitTimeout {
        task.cancel()
        throw error
    }
}

/// `task.value` for a task that cannot throw, bounded the same way.
@discardableResult
func value<T: Sendable>(
    of task: Task<T, Never>,
    _ what: String,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws -> T {
    do {
        return try await bounded(what, timeout: timeout, sourceLocation: sourceLocation) { await task.value }
    } catch let error as BoundedWaitTimeout {
        task.cancel()
        throw error
    }
}

/// Polls `condition` every millisecond of wall time until it holds, or records an issue naming `what` (and
/// `describe()`, the state seen last) after `timeout`.
@discardableResult
func waitUntil(
    _ what: String,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation,
    isolation: isolated (any Actor)? = #isolation,
    describe: () async -> String = { "" },
    _ condition: () async -> Bool
) async -> Bool {
    let start = ContinuousClock.now
    while true {
        if await condition() {
            return true
        }
        if Task.isCancelled || ContinuousClock.now - start >= timeout {
            let seen = await describe()
            let suffix = seen.isEmpty ? "" : "; \(seen)"
            Issue.record("Gave up after \(timeout) waiting for \(what)\(suffix)", sourceLocation: sourceLocation)
            return false
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
}
