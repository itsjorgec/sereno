// SensitiveActionsTests — the Flow gestures of ADR 0038 §2 on `AppModel` with `StubHostServices` recording the
// reasons (it never prompts): enabling a sensitive Flow asks once, saving an enabled Flow that gained a lock write
// asks and a refusal returns to the saved version as one undo entry, a second gesture during a prompt is refused
// without asking, and `off` / `unavailable` never ask. The webhook, export, credential and setting gestures are in
// `SettingsTests`, `ExportModelTests`, `CredentialsModelTests` and `StartupModelTests`.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Sensitive actions (ADR 0038)")
@MainActor
struct SensitiveActionsTests {
    static let garage = Device(
        id: DeviceFixtures.id(7), backend: "homekit", name: "Garage Door", room: "Garage", type: .garageDoor,
        capabilities: [.targetPosition], reachable: true, lastSeen: nil, state: ["target_position": "closed"]
    )

    let stub = StubHostServices()
    let runtime: AppRuntime
    let app: AppModel

    init() throws {
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "homekit", devices: [DeviceFixtures.lock, Self.garage])],
            clock: ManualClock(now: UITest.t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        stub.status.sensitiveConfirmation = .on
        app = try AppModel(
            runtime: runtime, services: stub, defaults: UITest.defaults(), clipboard: MemoryClipboard(),
            autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
    }

    /// A fresh action (its own id) on every read: action ids are unique across stored Flows.
    static var lockWrite: Action {
        Action(
            slug: "lock_up", type: .deviceAction, name: "Lock up",
            config: ["device_id": .string(DeviceFixtures.lock.id.rawValue), "capability": "lock", "value": "secured"],
            position: Point(x: 0, y: 140)
        )
    }

    static func flow(name: String, enabled: Bool, actions: [Action]) -> Flow {
        Flow(
            slug: Slug.derive(from: name), name: name, enabled: enabled,
            actions: [Action(slug: "start", type: .schedule, name: "Start")] + actions
        )
    }

    private func started() async throws {
        await runtime.start()
        try await UITest.waitUntil("the simulated devices") { await runtime.deviceHub?.devices().count == 2 }
    }

    private func stored(_ id: FlowID) async throws -> Flow? {
        try await runtime.flowRepository?.flow(id: id)
    }

    private func save(_ flow: Flow) async throws -> Flow {
        let saved = try #require(await app.persist(flow, doing: "save"), "\(app.message ?? "")")
        app.replace(saved)
        return saved
    }

    @Test("enabling a sensitive Flow asks once with its reason; a refusal leaves it off")
    func enablingAsks() async throws {
        try await started()
        let flow = try await save(Self.flow(name: "Night lock", enabled: false, actions: [Self.lockWrite]))
        stub.answer = false
        await app.setEnabled(true, for: flow.id)
        #expect(stub.reasons == ["enable “Night lock”, which controls the Front Door lock"])
        #expect(app.flow(flow.id)?.enabled == false)
        #expect(try await stored(flow.id)?.enabled == false)

        stub.answer = true
        await app.setEnabled(true, for: flow.id)
        #expect(stub.reasons.count == 2)
        #expect(try await stored(flow.id)?.enabled == true)

        await app.setEnabled(false, for: flow.id)
        #expect(stub.reasons.count == 2, "disabling never asks")
        #expect(try await stored(flow.id)?.enabled == false)
        await runtime.stop()
    }

    @Test("a garage door write names the door; a Flow without a sensitive write never asks")
    func garageAndPlainFlows() async throws {
        try await started()
        let garage = try await save(Self.flow(name: "Open up", enabled: false, actions: [Action(
            slug: "open", type: .deviceAction, name: "Open",
            config: ["device_id": .string(Self.garage.id.rawValue), "capability": "target_position", "value": "open"]
        )]))
        await app.setEnabled(true, for: garage.id)
        #expect(stub.reasons == ["enable “Open up”, which controls the Garage Door"])

        let plain = try await save(Self.flow(name: "Porch", enabled: false, actions: []))
        await app.setEnabled(true, for: plain.id)
        #expect(stub.reasons.count == 1)
        #expect(try await stored(plain.id)?.enabled == true)
        await runtime.stop()
    }

    @Test("off and unavailable never ask")
    func offAndUnavailable() async throws {
        try await started()
        for state in [SensitiveConfirmation.off, .unavailable] {
            stub.status.sensitiveConfirmation = state
            stub.answer = false
            let flow = try await save(Self.flow(
                name: "Lock \(state.rawValue)",
                enabled: false,
                actions: [Self.lockWrite]
            ))
            await app.setEnabled(true, for: flow.id)
            #expect(try await stored(flow.id)?.enabled == true, "\(state)")
            #expect(await app.confirmSensitive("anything"))
        }
        #expect(stub.reasons.isEmpty)
        await runtime.stop()
    }

    @Test("NoHostServices keeps unavailable and never asks")
    func noHostServices() async {
        let host = NoHostServices()
        #expect(host.status.sensitiveConfirmation == .unavailable)
        #expect(await host.confirmSensitiveAction(reason: "anything"))
    }

    @Test("saving an enabled Flow that gained a lock write asks; a refusal restores the saved version, one ⌘Z away")
    func saveGainedWriteAsks() async throws {
        try await started()
        let flow = try await save(Self.flow(name: "Evening", enabled: true, actions: []))
        app.open(flow.id)
        let document = try #require(app.document)
        document.update { $0.actions.append(Self.lockWrite) }
        stub.answer = false
        await document.save()
        #expect(stub.reasons == ["save “Evening” while it is enabled; it now controls the Front Door lock"])
        #expect(document.flow.action("lock_up") == nil, "back to the saved version")
        #expect(document.saveState == .saved, "a refused save does not retry until the next edit")
        #expect(try await stored(flow.id)?.action("lock_up") == nil)
        await document.flush()
        #expect(stub.reasons.count == 1, "flush has nothing to save")

        document.undo()
        #expect(document.flow.action("lock_up") != nil, "⌘Z brings the dropped edit back")
        stub.answer = true
        await document.save()
        #expect(stub.reasons.count == 2)
        #expect(try await stored(flow.id)?.action("lock_up") != nil)

        document.update { $0.name = "Evening routine" }
        await document.save()
        #expect(stub.reasons.count == 2, "a save that adds no sensitive write does not ask")
        await runtime.stop()
    }

    @Test("saving a disabled Flow that gained a lock write does not ask")
    func disabledSaveDoesNotAsk() async throws {
        try await started()
        let flow = try await save(Self.flow(name: "Draft", enabled: false, actions: []))
        app.open(flow.id)
        let document = try #require(app.document)
        document.update { $0.actions.append(Self.lockWrite) }
        await document.save()
        #expect(stub.reasons.isEmpty)
        #expect(try await stored(flow.id)?.action("lock_up") != nil)
        await runtime.stop()
    }

    @Test("a second gesture while a prompt is up is refused without asking; Back / Forward stand down meanwhile")
    func onePromptAtATime() async throws {
        try await started()
        let flow = try await save(Self.flow(name: "Night lock", enabled: false, actions: [Self.lockWrite]))
        stub.holdsPrompt = true
        let first = Task { await app.setEnabled(true, for: flow.id) }
        try await UITest.waitUntil("the first prompt") { stub.reasons.count == 1 }
        // A failed wait must not reach the second call, which would then hold a prompt of its own forever.
        try #require(app.isConfirmingSensitive)
        #expect(app.isNavigationBlocked)
        #expect(await app.confirmSensitive(SensitiveReason.exportEverything) == false)
        #expect(stub.reasons.count == 1, "no second reason recorded")
        stub.release()
        await first.value
        #expect(!app.isConfirmingSensitive)
        #expect(!app.isNavigationBlocked)
        #expect(try await stored(flow.id)?.enabled == true)
        await runtime.stop()
    }
}
