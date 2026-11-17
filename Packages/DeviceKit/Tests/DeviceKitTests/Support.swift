import DeviceKit
import FlowEngine
import Foundation
import Testing

// Bounded waits. A test that waits for something the code under test never does must FAIL, not hang.
// `.timeLimit` cannot stop a hang on its own: it cancels the test's task, and a task suspended in a
// `withCheckedContinuation` that nobody resumes (no cancellation handler) never wakes, so the test never returns
// and the process sits at 0 % CPU. Every helper here therefore wakes on its own after `testWaitLimit` of wall-clock
// time (or when the test is cancelled), records an issue saying what it waited for and what it had, and returns.
// The work being waited for is in-process actor hops, so the bound is wall-clock: the manual clock does not move
// unless the test moves it.

/// How long a test waits for in-process work before it fails (never reached by a passing test).
let testWaitLimit: Duration = .seconds(5)

/// Waits until `clock` has a sleeper (at `deadline`, or any sleeper when `nil`). Polls `sleeperDeadlines` rather
/// than calling `ManualClock.waitForSleeper`, whose continuation ignores cancellation and has no bound. Returns
/// `false` and records an issue after `timeout` or on cancellation.
@discardableResult
func waitForSleeper(
    on clock: ManualClock,
    deadline: Date? = nil,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation
) async -> Bool {
    let start = ContinuousClock.now
    while true {
        let deadlines = await clock.sleeperDeadlines
        let found = deadline.map { deadlines.contains($0) } ?? !deadlines.isEmpty
        if found {
            return true
        }
        if Task.isCancelled || ContinuousClock.now - start >= timeout {
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            let wanted = deadline.map { "a sleeper at \(format.format($0))" } ?? "any sleeper"
            let sleepers = deadlines.map { format.format($0) }
            Issue.record(
                "Gave up after \(timeout) waiting for \(wanted) on the manual clock; sleepers: \(sleepers)",
                sourceLocation: sourceLocation
            )
            return false
        }
        try? await Task.sleep(for: .milliseconds(1))
    }
}

/// Thrown by ``value(of:_:timeout:sourceLocation:)`` when the task did not finish in time.
struct BoundedWaitTimeout: Error, CustomStringConvertible {
    let description: String
}

/// The first of several outcomes to arrive; later ones are ignored.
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

/// Awaits `task.value` for at most `timeout`. `Task.value` on an unstructured task does not inherit the test's
/// cancellation, so a plain `try await task.value` can outlive `.timeLimit`; here a timeout (or the test being
/// cancelled) cancels `task`, records an issue and throws ``BoundedWaitTimeout`` without waiting for it.
func value<T: Sendable>(
    of task: Task<T, any Error>,
    _ what: String,
    timeout: Duration = testWaitLimit,
    sourceLocation: SourceLocation = #_sourceLocation
) async throws -> T {
    // `nil` means the timer won; a `Result` means the task finished.
    let first = FirstOutcome<Result<T, any Error>?>()
    Task {
        do {
            try await first.offer(.success(task.value))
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
        task.cancel()
        Issue.record("Gave up after \(timeout) waiting for \(what)", sourceLocation: sourceLocation)
        throw BoundedWaitTimeout(description: "\(what) did not finish within \(timeout)")
    }
    return try outcome.get()
}

/// Builds a `Device` for tests without going through the fixture, defaulting most fields.
func makeDevice(
    id: DeviceID,
    name: String = "Test Device",
    room: String? = nil,
    type: DeviceType = .light,
    capabilities: [Capability],
    reachable: Bool = true,
    state: [String: JSONValue] = [:]
) -> Device {
    Device(
        id: id,
        backend: id.backend,
        name: name,
        room: room,
        type: type,
        capabilities: capabilities,
        reachable: reachable,
        lastSeen: nil,
        state: state
    )
}

/// Awaits the first event in `stream` matching `predicate`, or `nil` after `timeout` — a
/// timeout-guarded alternative to an open-ended `for await` loop for stream tests (never longer
/// than 100 ms, per the harness's test-writing rules).
func firstEvent(
    in stream: AsyncStream<DeviceEvent>,
    timeout: Duration = .milliseconds(100),
    where predicate: @escaping @Sendable (DeviceEvent) -> Bool
) async -> DeviceEvent? {
    await withTaskGroup(of: DeviceEvent?.self) { group in
        group.addTask {
            for await event in stream where predicate(event) {
                return event
            }
            return nil
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return nil
        }
        let result = await group.next()
        group.cancelAll()
        return result.flatMap(\.self)
    }
}

/// A latch: `wait()` suspends until `release()`, and returns at once after it. Tests release it on every path, so
/// nothing stays suspended once the test returns.
actor Latch {
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivals = 0

    func wait() async {
        arrivals += 1
        guard !released else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
    }
}
