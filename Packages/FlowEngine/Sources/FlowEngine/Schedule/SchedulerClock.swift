// SchedulerClock — the injected time source of the Scheduler (ADR 0024 "Clock injection", ADR 0017).

import Foundation

/// Wall-clock time plus a cancellable sleep, injected into ``Scheduler`` so every schedule rule is testable
/// without waiting (ADR 0024).
///
/// `now` is `async` so that ``ManualClock`` can be an actor: ADR 0017 rules out locks, and an actor's mutable
/// time can only be read across an isolation hop.
public protocol SchedulerClock: Sendable {
    /// The current wall-clock instant.
    var now: Date { get async }
    /// Suspends until `deadline` (returns at once when it has passed); throws `CancellationError` when the
    /// calling task is cancelled.
    func sleep(until deadline: Date) async throws
}

/// Production clock: `Date()` for the time, `ContinuousClock` for the sleep (ADR 0024).
///
/// The sleep is the wall-clock delta measured on a clock that keeps counting while the Mac sleeps, so after a
/// wake the scheduler runs at once and sees what it missed; clock changes are handled by ``Scheduler/wake()``.
public struct SystemClock: SchedulerClock {
    public init() {}

    public var now: Date {
        Date()
    }

    public func sleep(until deadline: Date) async throws {
        let delta = deadline.timeIntervalSinceNow
        guard delta > 0 else {
            try Task.checkCancellation()
            return
        }
        try await ContinuousClock().sleep(for: .seconds(min(delta, 1e12)))
    }
}

/// Test clock whose time only moves when ``advance(to:)`` or ``advance(by:)`` is called (ADR 0024).
///
/// Sleepers register a continuation with their deadline; advancing resumes every sleeper whose deadline is at
/// or before the new time. ``waitForSleeper(deadline:)`` lets a test wait until the scheduler has gone back to
/// sleep, so tests never race the scheduler's loop.
public actor ManualClock: SchedulerClock {
    private struct Sleeper {
        let deadline: Date
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct Waiter {
        let deadline: Date?
        let continuation: CheckedContinuation<Bool, Never>
    }

    public private(set) var now: Date
    private var sleepers: [Int: Sleeper] = [:]
    private var waiters: [Int: Waiter] = [:]
    private var nextID = 0

    public init(now: Date) {
        self.now = now
    }

    /// The deadlines of the tasks currently asleep, earliest first.
    public var sleeperDeadlines: [Date] {
        sleepers.values.map(\.deadline).sorted()
    }

    public func sleep(until deadline: Date) async throws {
        guard deadline > now else {
            try Task.checkCancellation()
            return
        }
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                resumeWaiters()
            }
        } onCancel: {
            Task { await self.cancelSleeper(id) }
        }
    }

    /// Moves the time to `date` (forwards or, to simulate a clock change, backwards) and resumes every
    /// sleeper whose deadline is at or before it.
    public func advance(to date: Date) {
        now = date
        for (id, sleeper) in sleepers where sleeper.deadline <= date {
            sleepers[id] = nil
            sleeper.continuation.resume()
        }
    }

    /// Moves the time forward by `interval` seconds.
    public func advance(by interval: TimeInterval) {
        advance(to: now.addingTimeInterval(interval))
    }

    /// Returns `true` once some task is asleep on this clock — with exactly `deadline` when one is given — or
    /// `false` as soon as the waiting task is cancelled, so a test whose sleeper never comes can still end.
    @discardableResult
    public func waitForSleeper(deadline: Date? = nil) async -> Bool {
        if hasSleeper(deadline) {
            return true
        }
        let id = nextID
        nextID += 1
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                waiters[id] = Waiter(deadline: deadline, continuation: continuation)
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    private func hasSleeper(_ deadline: Date?) -> Bool {
        guard let deadline else { return !sleepers.isEmpty }
        return sleepers.values.contains { $0.deadline == deadline }
    }

    private func resumeWaiters() {
        for (id, waiter) in waiters where hasSleeper(waiter.deadline) {
            waiters[id] = nil
            waiter.continuation.resume(returning: true)
        }
    }

    private func cancelWaiter(_ id: Int) {
        waiters.removeValue(forKey: id)?.continuation.resume(returning: false)
    }

    private func cancelSleeper(_ id: Int) {
        sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError())
    }
}
