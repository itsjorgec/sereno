// HomeKitAccessRuntimeTests — what `RuntimeStatus.backendStates["homekit"]` reads while the Home access prompt is
// pending, after it is answered yes, and after it is refused (the first-launch permission sheet keys on it).

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Testing

/// Stands in for `HomeKitAdapter` on first launch: `connect()` waits for `answer(_:)` (the system prompt). Refused,
/// it reports `notAuthorized` on `events` and then throws the session's error, the adapter's order
/// (`HomeKitAdapter.receive(.authorization)`); allowed, it returns. One subscriber only (the hub's pump).
actor PromptedHomeBackend: DeviceBackend {
    nonisolated let id = DeviceKit.homeKitBackendID
    nonisolated let events: AsyncStream<DeviceEvent>
    private nonisolated let sink: AsyncStream<DeviceEvent>.Continuation
    private nonisolated let answers: AsyncStream<Bool>
    private nonisolated let answerer: AsyncStream<Bool>.Continuation
    private nonisolated let resumes: AsyncStream<Void>
    private nonisolated let resumer: AsyncStream<Void>.Continuation

    init() {
        (events, sink) = AsyncStream.makeStream(of: DeviceEvent.self, bufferingPolicy: .unbounded)
        (answers, answerer) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .unbounded)
        (resumes, resumer) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .unbounded)
    }

    /// The user answers the prompt.
    nonisolated func answer(_ allowed: Bool) {
        answerer.yield(allowed)
    }

    /// Lets a refused `connect()` throw (after the test has seen the reported state reach the hub).
    nonisolated func resume() {
        resumer.yield()
    }

    func connect() async throws {
        var allowed = false
        for await answer in answers {
            allowed = answer
            break
        }
        if allowed {
            return
        }
        sink.yield(.backendStateChanged(backend: id, state: .notAuthorized))
        for await _ in resumes {
            break
        }
        var session = HomeKitSession(backend: id)
        _ = session.handle(.authorizationChanged(.denied(restricted: false)))
        throw session.connectionError ?? .backendUnavailable(backend: id, reason: DeviceError.notAuthorizedReason)
    }

    func devices() async throws -> [Device] {
        []
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }
}

@Suite("AppRuntime: HomeKit access on first launch")
struct HomeKitAccessRuntimeTests {
    static let homekit = DeviceKit.homeKitBackendID

    static func runtime(_ backend: PromptedHomeBackend) -> AppRuntime {
        AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [backend],
            clock: ManualClock(now: RuntimeHarness.t0),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
    }

    /// Polls `condition` every 5 ms of wall time; records an issue after `testWaitLimit`.
    static func waitUntil(
        _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
        return false
    }

    static func homeKitState(_ runtime: AppRuntime) async -> BackendState? {
        await runtime.status.backendStates[homekit]
    }

    @Test("prompt pending reads connecting; allowed reads connected")
    func promptPendingThenAllowed() async {
        let backend = PromptedHomeBackend()
        let runtime = Self.runtime(backend)
        await runtime.start()
        #expect(await Self.homeKitState(runtime) == .connecting)
        backend.answer(true)
        await #expect(Self.waitUntil("connected") { await Self.homeKitState(runtime) == .connected })
        await runtime.stop()
    }

    @Test("refused reads notAuthorized while connecting and after the failed connect")
    func refused() async {
        let backend = PromptedHomeBackend()
        let runtime = Self.runtime(backend)
        await runtime.start()
        #expect(await Self.homeKitState(runtime) == .connecting)
        backend.answer(false)
        await #expect(Self.waitUntil("the reported notAuthorized") {
            await runtime.deviceHub?.backendState(Self.homekit) == .notAuthorized
        })
        #expect(await Self.homeKitState(runtime) == .notAuthorized)
        backend.resume()
        await #expect(Self.waitUntil("the connect to finish") {
            await runtime.deviceHub?.backendError(Self.homekit) != nil
        })
        // `connectAll` has returned: the hub's catch ran. A refused Home must still read as refused.
        #expect(await Self.homeKitState(runtime) == .notAuthorized)
        await runtime.stop()
    }
}
