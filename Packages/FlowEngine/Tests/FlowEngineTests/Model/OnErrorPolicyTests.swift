import FlowEngine
import Testing

@Suite("OnErrorPolicy")
struct OnErrorPolicyTests {
    @Test("Reads on_error and retry out of an action's config")
    func parsesFromConfig() {
        #expect(OnErrorPolicy(config: [:]) == .stop)
        #expect(OnErrorPolicy(config: ["on_error": "stop"]) == .stop)
        #expect(OnErrorPolicy(config: ["on_error": "continue"]) == .continue)
        #expect(OnErrorPolicy(config: ["on_error": "explode"]) == .stop)
        #expect(OnErrorPolicy(config: ["on_error": 7]) == .stop)
        #expect(OnErrorPolicy(config: [
            "on_error": "retry",
            "retry": ["count": 2, "backoff": "exponential"],
        ]) == .retry(count: 2, backoff: .exponential))
        #expect(OnErrorPolicy(config: [
            "on_error": "retry",
            "retry": ["count": 5, "backoff": "fixed"],
        ]) == .retry(count: 5, backoff: .fixed))
    }

    @Test("Retry defaults to 3 attempts with exponential backoff when the config omits them")
    func retryDefaults() {
        #expect(OnErrorPolicy(config: ["on_error": "retry"]) == .retry(count: 3, backoff: .exponential))
        #expect(OnErrorPolicy(config: ["on_error": "retry", "retry": ["count": 1]])
            == .retry(count: 1, backoff: .exponential))
        #expect(OnErrorPolicy(config: ["on_error": "retry", "retry": ["backoff": "fixed"]])
            == .retry(count: 3, backoff: .fixed))
        #expect(OnErrorPolicy(config: ["on_error": "retry", "retry": ["backoff": "linear"]])
            == .retry(count: 3, backoff: .exponential))
        #expect(OnErrorPolicy.default == .stop)
        #expect(OnErrorPolicy.defaultRetryCount == 3)
        #expect(OnErrorPolicy.defaultRetryBackoff == .exponential)
        #expect(OnErrorPolicy.Backoff.allCases.map(\.rawValue) == ["fixed", "exponential"])
    }

    @Test("The sample Flow's actions carry the mockup's policies")
    func sampleFlowPolicies() throws {
        let flow = SampleFlow.eveningMotionLights
        let lampOn = try #require(flow.action("lamp_on"))
        #expect(lampOn.onError == .retry(count: 2, backoff: .exponential))
        #expect(lampOn.timeoutSeconds == 10)
        #expect(try #require(flow.action("after_sunset")).onError == .stop)
        #expect(try #require(flow.action("notify_arrival")).onError == .continue)
        #expect(try #require(flow.action("log_to_sheet")).onError == .continue)
        #expect(try #require(flow.action("wait_10m")).timeoutSeconds == 900)
        #expect(try #require(flow.action("motion_detected")).onError == .stop)
    }

    @Test("timeout_seconds defaults to 30 when the config omits it")
    func timeoutDefault() {
        let action = Action(slug: "bare", type: .notify, name: "Bare")
        #expect(action.timeoutSeconds == 30)
        #expect(Action.defaultTimeoutSeconds == 30)
        #expect(action.onError == .stop)
        #expect(action.category == .io)
        #expect(!action.isTrigger)
    }

    @Test("Policy keywords round-trip to the config vocabulary")
    func keywords() {
        #expect(OnErrorPolicy.stop.configKeyword == "stop")
        #expect(OnErrorPolicy.continue.configKeyword == "continue")
        #expect(OnErrorPolicy.retry(count: 1, backoff: .fixed).configKeyword == "retry")
    }
}
