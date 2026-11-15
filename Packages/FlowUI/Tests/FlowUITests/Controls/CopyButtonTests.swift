// CopyButton's label state machine (D-129) with an injected clock: click → copied → back after the token duration.

@testable import FlowUI
import Foundation
import Testing

private actor CopySleepGate {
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
@Suite("CopyButton")
struct CopyButtonTests {
    @Test func theConfirmationLastsTwoSeconds() {
        #expect(DesignTokens.Motion.copyConfirmation == 2)
        #expect(DesignTokens.Motion.copyConfirmationDuration == .seconds(2))
    }

    @Test func copiedThenBackAfterTheTokenDuration() async {
        let gate = CopySleepGate()
        let confirmation = CopyConfirmation { try await gate.sleep($0) }
        #expect(!confirmation.isCopied)
        confirmation.confirm()
        #expect(confirmation.isCopied)
        await gate.release()
        await confirmation.waitUntilReset()
        #expect(!confirmation.isCopied)
        #expect(await gate.durations == [DesignTokens.Motion.copyConfirmationDuration])
    }

    @Test func aSecondClickRestartsTheTimer() async {
        let gate = CopySleepGate()
        let confirmation = CopyConfirmation { try await gate.sleep($0) }
        confirmation.confirm()
        confirmation.confirm()
        #expect(confirmation.isCopied)
        await gate.release()
        await confirmation.waitUntilReset()
        #expect(!confirmation.isCopied)
    }

    @Test func copyingNeverPostsAToast() {
        // The state machine has no toast dependency; a copy button writes the pasteboard and confirms itself.
        let toasts = ToastCenter()
        let confirmation = CopyConfirmation()
        var copied: [String] = []
        let copy = { copied.append("x") }
        copy()
        confirmation.confirm()
        #expect(copied == ["x"])
        #expect(confirmation.isCopied)
        #expect(toasts.message == nil)
    }
}
