import FlowEngine
@testable import FlowUI
import Testing

struct VerifyTrackerTests {
    @Test func matchingNotificationVerifies() {
        let state = VerifyState.verifying(expected: .number(50))
        #expect(VerifyTracker.receive(.number(50), in: state) == .verified(value: .number(50)))
    }

    @Test func numbersMatchWithinOneUnit() {
        #expect(VerifyTracker.matches(.number(50), .number(51)))
        #expect(!VerifyTracker.matches(.number(50), .number(53)))
    }

    @Test func differingNotificationKeepsWaiting() {
        let state = VerifyState.verifying(expected: .bool(true))
        #expect(VerifyTracker.receive(.bool(false), in: state) == state)
    }

    @Test func notificationOutsideVerifyingIsIgnored() {
        #expect(VerifyTracker.receive(.bool(true), in: .writing) == .writing)
        #expect(VerifyTracker.receive(.bool(true), in: .idle) == .idle)
    }

    @Test func readBackConfirmsOrRefutes() {
        let state = VerifyState.verifying(expected: .string("secured"))
        #expect(VerifyTracker.finish(state, readBack: .string("secured")) == .verified(value: .string("secured")))
        #expect(VerifyTracker.finish(state, readBack: .string("jammed")) == .notVerified(readBack: .string("jammed")))
        #expect(VerifyTracker.finish(state, readBack: nil) == .notVerified(readBack: nil))
    }

    @Test func objectsCompareMemberwise() {
        let expected: JSONValue = .object(["h": 10, "s": 20, "b": 30])
        #expect(VerifyTracker.matches(expected, .object(["h": 10, "s": 20, "b": 30, "extra": 1])))
        #expect(!VerifyTracker.matches(expected, .object(["h": 10, "s": 90, "b": 30])))
    }

    @Test func stateTexts() {
        #expect(VerifyState.idle.text == nil)
        #expect(VerifyState.verifying(expected: .null).text == "Verifying…")
        #expect(VerifyState.notVerified(readBack: nil).text == "Not verified")
        #expect(VerifyState.verifying(expected: .null).isBusy)
        #expect(!VerifyState.verified(value: .null).isBusy)
    }
}
