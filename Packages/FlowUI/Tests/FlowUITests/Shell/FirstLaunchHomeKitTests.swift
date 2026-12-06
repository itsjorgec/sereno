import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

/// Stands in for `HomeKitAdapter` on a refused Home: `connect()` reports `notAuthorized` on `events`, then throws the
/// session's error, the adapter's order (`HomeKitAdapter.receive(.authorization)`). One subscriber only.
private actor RefusedHomeBackend: DeviceBackend {
    nonisolated let id = DeviceKit.homeKitBackendID
    nonisolated let events: AsyncStream<DeviceEvent>
    private nonisolated let sink: AsyncStream<DeviceEvent>.Continuation

    init() {
        (events, sink) = AsyncStream.makeStream(of: DeviceEvent.self, bufferingPolicy: .unbounded)
    }

    func connect() async throws {
        sink.yield(.backendStateChanged(backend: id, state: .notAuthorized))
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

/// First launch with Home access refused: once the connect has failed, the permission sheet (#33) shows and every
/// other reader of the HomeKit state says "no access", not "reconnecting".
@MainActor
struct FirstLaunchHomeKitTests {
    @Test func refusedHomeShowsThePermissionSheetAfterTheFailedConnect() async throws {
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [RefusedHomeBackend()],
            clock: ManualClock(now: Date(timeIntervalSince1970: 1_790_769_600)),
            notificationChannels: [],
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        let hub = try #require(await runtime.deviceHub)
        let deadline = ContinuousClock.now + testWaitLimit
        while await hub.backendError(DeviceKit.homeKitBackendID) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await hub.backendError(DeviceKit.homeKitBackendID) != nil, "the connect failed within testWaitLimit")
        let status = await runtime.status

        #expect(status.backendStates[DeviceKit.homeKitBackendID] == .notAuthorized)
        #expect(HomeKitHealthSummary.needsHomeKitPermission(status), "the permission sheet shows")
        #expect(HomeKitHealthSummary(status: status).label == "Not authorized")
        #expect(await HomeAnswer.hasAnswered(hub), "the inspector and canvas treat the Home as answered")
        let devices = DevicesModel(
            hubProvider: { nil }, status: { status },
            defaults: UserDefaults(suiteName: "first-launch-\(UUID().uuidString)") ?? UserDefaults()
        )
        #expect(devices.homeKitOffReason?.hasPrefix("Sereno has no access to HomeKit.") == true)
        await runtime.stop()
    }
}
