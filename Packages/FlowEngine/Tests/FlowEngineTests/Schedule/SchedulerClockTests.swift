import FlowEngine
import Foundation
import Testing

@Suite("SchedulerClock")
struct SchedulerClockTests {
    typealias Fix = ScheduleFixture

    @Test("ManualClock resumes sleepers whose deadline passed, and only those")
    func manualAdvance() async throws {
        let clock = ManualClock(now: Fix.date("2026-09-30T06:00:00Z"))
        let first = Task { try await clock.sleep(until: Fix.date("2026-09-30T06:01:00Z")) }
        let second = Task { try await clock.sleep(until: Fix.date("2026-09-30T06:02:00Z")) }
        await waitForSleeper(on: clock, deadline: Fix.date("2026-09-30T06:01:00Z"))
        await waitForSleeper(on: clock, deadline: Fix.date("2026-09-30T06:02:00Z"))
        #expect(await clock.sleeperDeadlines.count == 2)
        await clock.advance(by: 60)
        try await value(of: first, "the 06:01 sleeper")
        #expect(await clock.sleeperDeadlines == [Fix.date("2026-09-30T06:02:00Z")])
        await clock.advance(to: Fix.date("2026-09-30T07:00:00Z"))
        try await value(of: second, "the 06:02 sleeper")
        #expect(await clock.now == Fix.date("2026-09-30T07:00:00Z"))
        #expect(await clock.sleeperDeadlines.isEmpty)
    }

    @Test("ManualClock returns at once for a past deadline and throws when cancelled")
    func manualCancel() async throws {
        let clock = ManualClock(now: Fix.date("2026-09-30T06:00:00Z"))
        try await clock.sleep(until: Fix.date("2026-09-30T05:00:00Z"))
        let sleeper = Task { try await clock.sleep(until: .distantFuture) }
        await waitForSleeper(on: clock)
        sleeper.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: sleeper, "the cancelled sleeper") }
        let precancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await clock.sleep(until: .distantFuture)
        }
        await #expect(throws: CancellationError.self) { try await value(of: precancelled, "the pre-cancelled sleeper") }
        let pastAndCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await clock.sleep(until: .distantPast)
        }
        await #expect(throws: CancellationError.self) {
            try await value(of: pastAndCancelled, "the cancelled past sleeper")
        }
    }

    @Test("ManualClock.waitForSleeper returns false when its task is cancelled, true once the sleeper comes")
    func waitForSleeperCancellation() async throws {
        let clock = ManualClock(now: Fix.date("2026-09-30T06:00:00Z"))
        let waiting = Task { await clock.waitForSleeper(deadline: Fix.date("2026-09-30T06:01:00Z")) }
        try await Task.sleep(for: .milliseconds(10)) // lets the wait register first; either order must return false
        waiting.cancel()
        #expect(try await value(of: waiting, "the cancelled sleeper wait") == false)
        let precancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await clock.waitForSleeper()
        }
        #expect(try await value(of: precancelled, "the pre-cancelled sleeper wait") == false)
        let found = Task { await clock.waitForSleeper(deadline: Fix.date("2026-09-30T06:01:00Z")) }
        let sleeper = Task { try await clock.sleep(until: Fix.date("2026-09-30T06:01:00Z")) }
        #expect(try await value(of: found, "the sleeper wait") == true)
        #expect(await clock.waitForSleeper() == true)
        sleeper.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: sleeper, "the cancelled sleeper") }
    }

    @Test("SystemClock reads the wall clock and sleeps briefly")
    func system() async throws {
        let clock = SystemClock()
        #expect(abs(clock.now.timeIntervalSinceNow) < 1)
        try await clock.sleep(until: Date(timeIntervalSinceNow: -10))
        try await clock.sleep(until: Date(timeIntervalSinceNow: 0.01))
        let sleeper = Task { try await clock.sleep(until: .distantFuture) }
        sleeper.cancel()
        await #expect(throws: CancellationError.self) {
            try await value(of: sleeper, "the cancelled system sleeper")
        }
    }
}
