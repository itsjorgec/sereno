import DeviceKit
import FlowEngine
import Foundation
import Testing

/// Stands in for `HomeKitAdapter` when Home access is refused. The adapter's session turns HomeKit's denied
/// callback into `backendStateChanged(.notAuthorized)` on `events` and only then fails the waiting `connect()` with
/// `HomeKitSession.connectionError` (`HomeKitAdapter.receive(.authorization)`). `connect()` here does the same and
/// waits for `release()` between the two, so a test can hold the order the adapter gives: the hub has seen
/// `notAuthorized` before `connect()` throws. One subscriber only (the hub's pump): `events` is a single stream.
actor RefusedBackend: DeviceBackend {
    enum Mode {
        /// Reports `notAuthorized`, waits for `release()`, then throws `error`.
        case reportsThenThrows
        /// Throws `error` without reporting a state first.
        case throwsOnly
    }

    nonisolated let id: String
    nonisolated let events: AsyncStream<DeviceEvent>
    private nonisolated let sink: AsyncStream<DeviceEvent>.Continuation
    private nonisolated let gate: AsyncStream<Void>
    private nonisolated let opener: AsyncStream<Void>.Continuation
    private let mode: Mode
    private let error: DeviceError

    init(id: String = DeviceKit.homeKitBackendID, mode: Mode, error: DeviceError) {
        self.id = id
        self.mode = mode
        self.error = error
        (events, sink) = AsyncStream.makeStream(of: DeviceEvent.self, bufferingPolicy: .unbounded)
        (gate, opener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .unbounded)
    }

    /// The error `HomeKitAdapter.connect()` throws on a refused Home.
    static func sessionError(backend: String = DeviceKit.homeKitBackendID) throws -> DeviceError {
        var session = HomeKitSession(backend: backend)
        _ = session.handle(.authorizationChanged(.denied(restricted: false)))
        return try #require(session.connectionError)
    }

    nonisolated func release() {
        opener.yield()
        opener.finish()
    }

    func connect() async throws {
        if mode == .reportsThenThrows {
            sink.yield(.backendStateChanged(backend: id, state: .notAuthorized))
            for await _ in gate {
                break
            }
        }
        throw error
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

@Suite("DeviceHub: a refused Home")
struct DeviceHubRefusedAccessTests {
    let homekit = DeviceKit.homeKitBackendID

    /// Polls `condition` until it holds; records an issue and returns `false` after `testWaitLimit`.
    func eventually(
        _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: () async -> Bool
    ) async -> Bool {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < testWaitLimit {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(1))
        }
        Issue.record("Gave up after \(testWaitLimit) waiting for \(what)", sourceLocation: sourceLocation)
        return false
    }

    @Test("the backend's own notAuthorized survives the connect that then fails (the adapter's order)")
    func reportedNotAuthorizedIsKept() async throws {
        let backend = try RefusedBackend(mode: .reportsThenThrows, error: RefusedBackend.sessionError())
        let hub = DeviceHub()
        await hub.register(backend)
        let stream = await hub.events()
        let connect = Task<Void, any Error> { await hub.connectAll() }
        let seen = await eventually("the hub to record notAuthorized") {
            await hub.backendState(homekit) == .notAuthorized
        }
        backend.release()
        try await value(of: connect, "connectAll")
        #expect(seen)
        #expect(await hub.backendState(homekit) == .notAuthorized)
        #expect(try await hub.backendError(homekit) == RefusedBackend.sessionError())
        let disconnected = await firstEvent(in: stream) { event in
            event == .backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .disconnected)
        }
        #expect(disconnected == nil, "a refused Home is never announced as disconnected")
    }

    @Test("an authorisation failure alone reads as notAuthorized (whichever arrives first)")
    func authorizationErrorReadsAsNotAuthorized() async throws {
        let backend = try RefusedBackend(mode: .throwsOnly, error: RefusedBackend.sessionError())
        let hub = DeviceHub()
        await hub.register(backend)
        let stream = await hub.events()
        await hub.connectAll()
        #expect(await hub.backendState(homekit) == .notAuthorized)
        #expect(await hub.backendError(homekit) != nil)
        let event = await firstEvent(in: stream) { event in
            if case .backendStateChanged = event {
                return true
            }
            return false
        }
        #expect(event == .backendStateChanged(backend: DeviceKit.homeKitBackendID, state: .notAuthorized))
    }

    @Test("any other failed connect is still disconnected, with its error")
    func otherFailureIsDisconnected() async {
        let error = DeviceError.backendUnavailable(backend: homekit, reason: "homekit_error HMErrorDomain 4")
        let hub = DeviceHub()
        await hub.register(RefusedBackend(mode: .throwsOnly, error: error))
        await hub.connectAll()
        #expect(await hub.backendState(homekit) == .disconnected)
        #expect(await hub.backendError(homekit) == error)
    }
}
