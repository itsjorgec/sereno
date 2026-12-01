// HomesFinalQATests — ADR 0041 implementation item 6 (final QA): the cross-wave cases the per-wave rounds could
// miss, over SimulatedBackend's two invented homes ("Home A", primary; "Beach House", shared). Invented data only.

import DeviceKit
import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

/// Opens once, from any task.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters = []
    }
}

/// HomeKit's order on a first connect: the homes are announced (`homeUpdates`, from the first enumeration) before
/// `connect()` returns and the hub fetches the devices. `connect()` waits on `gate` after announcing.
actor EarlyHomesBackend: DeviceBackend {
    nonisolated let id = "homekit"
    nonisolated let inner: SimulatedBackend
    private let gate: Gate

    init(gate: Gate) throws {
        inner = try SimulatedBackend(
            id: "homekit",
            snapshotData: Data(contentsOf: RuntimeHarness.fixture("devices.json"))
        )
        self.gate = gate
    }

    func connect() async throws {
        await inner.setHomes(inner.homes())
        await gate.wait()
        try await inner.connect()
    }

    func devices() async throws -> [Device] {
        try await inner.devices()
    }

    func read(_ device: DeviceID, _ cap: Capability) async throws -> JSONValue {
        try await inner.read(device, cap)
    }

    func write(_ device: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        try await inner.write(device, cap, value)
    }

    nonisolated var events: AsyncStream<DeviceEvent> {
        inner.events
    }

    func homes() async -> [HomeInfo] {
        await inner.homes()
    }

    nonisolated var homeUpdates: AsyncStream<[HomeInfo]> {
        inner.homeUpdates
    }
}

@Suite("Homes final QA (ADR 0041 item 6)")
struct HomesFinalQATests {
    static let homeA = HomesRuntimeTests.homeA
    static let beach = HomesRuntimeTests.beach

    static func temporaryDatabase() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-homes-qa-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "sereno.sqlite")
    }

    static func motionFlow(_ slug: Slug, device: String, enabled: Bool = true) -> Flow {
        var flow = Flow(slug: slug, name: slug.rawValue, actions: [
            Action(slug: "start", type: .deviceEvent, name: "Start", config: [
                "device_id": .string(device), "capability": "motion", "condition": "changed",
            ]),
            Action(slug: "echo", type: .transform, name: "Echo", config: ["template": ["ok": true]]),
        ], edges: [Edge(from: "start", to: "echo")], returnAction: "echo")
        flow.enabled = enabled
        return flow
    }

    @Test("homes announced before the devices assign nothing; the pass runs once the devices are in")
    func assignmentWaitsForDevices() async throws {
        let url = Self.temporaryDatabase()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let deck = try await FlowRepository(database: AppDatabase.open(at: url))
            .save(Self.motionFlow("deck", device: HomesRuntimeTests.deckB))
        #expect(deck.homeID == nil)
        let gate = Gate()
        let runtime = try AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [EarlyHomesBackend(gate: gate)],
            clock: ManualClock(now: RuntimeHarness.t0),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        try await poll("homes cached from the early report") { await runtime.status.homes.count == 2 }
        await runtime.refreshHomes()
        let flows = try #require(await runtime.flowRepository)
        #expect(try await flows.flow(id: deck.id)?.homeID == nil, "no device known yet: no home is guessed")
        await gate.open()
        try await poll("assigned by its device") { try await flows.flow(id: deck.id)?.homeID == Self.beach }
        #expect(await runtime.homeAssignmentNotice() == nil, "nothing mixed or narrowed")
        await runtime.stop()
    }

    @Test("Duplicate to home and back through the runtime: each copy lives in its home, calls its home's Flow")
    func duplicateRoundTrip() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        try await poll("homes cached") { await harness.runtime.status.homes.count == 2 }
        let flows = try #require(await harness.runtime.flowRepository)
        for (home, marker) in [(Self.homeA, "a"), (Self.beach, "b")] {
            var callee = RuntimeHarness.flow("notify_all", trigger: .webhook, ["path": .string("notify-\(marker)")])
            callee.actions[1].config = ["template": ["home": .string(marker)]]
            callee.homeID = home
            try await harness.save(callee)
        }
        var source = Flow(slug: "porch", name: "Porch", actions: [
            Action(slug: "hook", type: .webhook, name: "Hook", config: ["path": "porch"]),
            Action(slug: "lamp", type: .deviceAction, name: "Lamp", config: [
                "device_id": .string(HomesRuntimeTests.lampA), "capability": "on_off", "value": true,
            ]),
            Action(slug: "tell", type: .sendToFlow, name: "Tell", config: [
                "target_flow": "notify_all", "mode": "wait", "payload": [:],
            ]),
        ], edges: [Edge(from: "hook", to: "lamp"), Edge(from: "lamp", to: "tell")], returnAction: "tell")
        source.homeID = Self.homeA
        source.enabled = true
        source = try await harness.save(source)

        // There: the mapping sheet's result (Beach House's lamp, a new path), saved disabled with a new id.
        var there = source
        there.homeID = Self.beach
        there.actions[0].config["path"] = "porch-beach_house"
        there.actions[1].config["device_id"] = .string(HomesRuntimeTests.lampB)
        let copy = try await harness.runtime.importFlow(there, replacing: nil)
        #expect(copy.homeID == Self.beach && copy.slug == "porch" && !copy.enabled && copy.id != source.id)
        #expect(try await flows.flow(slug: "porch", in: Self.homeA)?.id == source.id, "the source is untouched")

        // Back: Home A has a "porch" already, so Import as copy makes porch_2 there; Replace keeps the target's home.
        var back = copy
        back.homeID = Self.homeA
        back.actions[0].config["path"] = "porch-home_a"
        back.actions[1].config["device_id"] = .string(HomesRuntimeTests.lampA)
        let returned = try await harness.runtime.importFlow(back, replacing: nil)
        #expect(returned.homeID == Self.homeA && returned.slug == "porch_2")
        var replacing = back
        replacing.homeID = Self.beach
        let replaced = try await harness.runtime.importFlow(replacing, replacing: source.id)
        #expect(replaced.id == source.id && replaced.homeID == Self.homeA && !replaced.enabled)

        // The Beach House copy runs against Beach House: its lamp, its notify_all.
        let enabled = try await harness.runtime.setEnabled(flowID: copy.id, enabled: true)
        #expect(enabled.enabled)
        _ = try await harness.runtime.runFlow(flowID: copy.id)
        let run = try await harness.finishedRun(of: copy.id)
        #expect(run.status == .succeeded)
        let beachNotify = try #require(try await flows.flow(slug: "notify_all", in: Self.beach))
        let homeNotify = try #require(try await flows.flow(slug: "notify_all", in: Self.homeA))
        #expect(try await harness.runs(of: beachNotify.id).count == 1)
        #expect(try await harness.runs(of: homeNotify.id).isEmpty)
        await harness.runtime.stop()
    }
}
