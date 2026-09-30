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
        await clock.waitForSleeper(deadline: Fix.date("2026-09-30T06:01:00Z"))
        await clock.waitForSleeper(deadline: Fix.date("2026-09-30T06:02:00Z"))
        #expect(await clock.sleeperDeadlines.count == 2)
        await clock.advance(by: 60)
        try await first.value
        #expect(await clock.sleeperDeadlines == [Fix.date("2026-09-30T06:02:00Z")])
        await clock.advance(to: Fix.date("2026-09-30T07:00:00Z"))
        try await second.value
        #expect(await clock.now == Fix.date("2026-09-30T07:00:00Z"))
        #expect(await clock.sleeperDeadlines.isEmpty)
    }

    @Test("ManualClock returns at once for a past deadline and throws when cancelled")
    func manualCancel() async throws {
        let clock = ManualClock(now: Fix.date("2026-09-30T06:00:00Z"))
        try await clock.sleep(until: Fix.date("2026-09-30T05:00:00Z"))
        let sleeper = Task { try await clock.sleep(until: .distantFuture) }
        await clock.waitForSleeper()
        sleeper.cancel()
        await #expect(throws: CancellationError.self) { try await sleeper.value }
        let precancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await clock.sleep(until: .distantFuture)
        }
        await #expect(throws: CancellationError.self) { try await precancelled.value }
        let pastAndCancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await clock.sleep(until: .distantPast)
        }
        await #expect(throws: CancellationError.self) { try await pastAndCancelled.value }
    }

    @Test("SystemClock reads the wall clock and sleeps briefly")
    func system() async throws {
        let clock = SystemClock()
        #expect(abs(clock.now.timeIntervalSinceNow) < 1)
        try await clock.sleep(until: Date(timeIntervalSinceNow: -10))
        try await clock.sleep(until: Date(timeIntervalSinceNow: 0.01))
        let sleeper = Task { try await clock.sleep(until: .distantFuture) }
        sleeper.cancel()
        await #expect(throws: CancellationError.self) { try await sleeper.value }
    }
}
