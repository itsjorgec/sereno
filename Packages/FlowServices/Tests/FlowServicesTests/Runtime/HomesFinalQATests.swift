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
}
