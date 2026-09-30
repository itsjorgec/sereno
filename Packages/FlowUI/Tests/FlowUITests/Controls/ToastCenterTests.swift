// ToastCenter timing with an injected clock.

@testable import FlowUI
import Foundation
import Testing

/// A sleep that suspends until `release()` and records the requested durations.
private actor SleepGate {
    private var waiters: [CheckedContinuation<Void, any Error>] = []
    private(set) var durations: [Duration] = []
    private var released = false

    func sleep(_ duration: Duration) async throws {
        durations.append(duration)
        if released {
            return
        }
        try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let pending = waiters
        waiters = []
        for waiter in pending {
            waiter.resume()
        }
    }
}

@MainActor
@Suite("ToastCenter")
struct ToastCenterTests {
    @Test func defaultIsOneAndAHalfSeconds() {
        #expect(ToastCenter.defaultDuration == .milliseconds(1500))
    }

    @Test func showsThenClearsAfterTheDuration() async {
        let gate = SleepGate()
        let center = ToastCenter { try await gate.sleep($0) }
        center.show("Copied JSON")
        #expect(center.message == "Copied JSON")
        await Task.yield()
        await gate.release()
        await center.waitUntilDismissed()
        #expect(center.message == nil)
        #expect(await gate.durations == [.milliseconds(1500)])
    }

    @Test func immediateClockClears() async {
        let center = ToastCenter(displayDuration: .milliseconds(5)) { _ in }
        center.show("Hi")
        await center.waitUntilDismissed()
        #expect(center.message == nil)
    }

    @Test func secondToastSurvivesFirstTimer() async {
        let gate = SleepGate()
        let center = ToastCenter { try await gate.sleep($0) }
        center.show("one")
        await Task.yield()
        center.show("two")
        #expect(center.message == "two")
        await Task.yield()
        await gate.release()
        await center.waitUntilDismissed()
        #expect(center.message == nil)
    }

    @Test func dismissClearsAtOnce() {
        let gate = SleepGate()
        let center = ToastCenter { try await gate.sleep($0) }
        center.show("x")
        center.dismiss()
        #expect(center.message == nil)
    }
}
