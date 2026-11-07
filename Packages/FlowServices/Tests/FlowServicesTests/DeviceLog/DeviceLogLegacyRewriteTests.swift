import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Synchronization
import Testing

@Suite("Device log legacy rewrite on a type change (ADR 0034 §7)")
struct DeviceLogLegacyRewriteTests {
    static let heaterID = DeviceID(backend: "sim", accessory: "HC", service: "S1")
    static let active = "custom(\(HAPCharacteristic.active))"
    static let heater = Device(
        id: heaterID, backend: "sim", name: "Heat Pump", room: "Den", type: .heaterCooler,
        capabilities: [.onOff, .thermostatMode], reachable: true, lastSeen: nil,
        state: ["on_off": true, "thermostat_mode": "heat"]
    )
    /// The recorder's clock: later than the seeded log row, so a catch-up row is told apart from it.
    static let now = DeviceLogFixture.t0.addingTimeInterval(3600)

    static let flow = Flow(slug: "heat", name: "Heat", actions: [
        Action(slug: "power", type: .deviceEvent, name: "Power", config: [
            "device_id": .string(heaterID.rawValue), "capability": .string(active), "condition": "changed",
        ]),
    ])

    /// The heater cached as `heaterType` with one log row of its Active (`custom(0xB0)`) at `loggedActive`.
    static func seed(_ database: AppDatabase, heaterType: String, loggedActive: JSONValue = 1) async throws {
        let repository = DeviceLogRepository(database: database)
        try await repository.upsertDevices([
            DeviceCacheRow(id: heaterID.rawValue, backend: "sim", name: "Heat Pump", type: heaterType),
        ])
        try await repository.append([DeviceLogEntry(
            deviceID: heaterID.rawValue, capability: active, value: loggedActive, observedAt: DeviceLogFixture.t0
        )])
    }

    static func database(heaterType: String, loggedActive: JSONValue = 1) async throws -> (AppDatabase, FlowID) {
        let database = try AppDatabase.inMemory()
        try await seed(database, heaterType: heaterType, loggedActive: loggedActive)
        let saved = try await FlowRepository(database: database).save(flow)
        return (database, saved.id)
    }

    static func recorder(
        _ database: AppDatabase, onFlowsRewritten: (@Sendable ([FlowID]) async -> Void)? = nil
    ) async -> DeviceEventRecorder {
        let backend = SimulatedBackend(id: "sim", devices: [heater])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return DeviceEventRecorder(
            hub: hub, sink: DeviceLogRepository(database: database), database: database,
            clock: ManualClock(now: now), onFlowsRewritten: onFlowsRewritten
        )
    }

    static func capabilities(_ database: AppDatabase, _ flowID: FlowID) async throws -> (flow: String?, log: [String]) {
        let flow = try await FlowRepository(database: database).flow(id: flowID)
        let log = try await DeviceLogRepository(database: database).entries(matching: DeviceLogQuery(limit: 100))
        return (flow?.actions.first?.config["capability"]?.stringValue, log.map(\.capability))
    }

    /// Every `onFlowsRewritten` call, in order.
    final class Calls: Sendable {
        private let calls = Mutex<[[FlowID]]>([])

        var all: [[FlowID]] {
            calls.withLock { $0 }
        }

        func record(_ ids: [FlowID]) {
            calls.withLock { $0.append(ids) }
        }
    }

    @Test("a heater cached as unknown gets its Active rewritten to on_off once it arrives as a heater-cooler")
    func rewritesOnTypeChange() async throws {
        let (database, flowID) = try await Self.database(heaterType: "unknown")
        let recorder = await Self.recorder(database)
        await recorder.start()
        try await waitFor("the heater's cache row and the rewrite") {
            try await Self.capabilities(database, flowID).flow == "on_off"
        }
        let after = try await Self.capabilities(database, flowID)
        #expect(after.flow == "on_off")
        // The logged 1 is the heater's `true`: the catch-up adds no row for it.
        #expect(after.log == ["on_off"])
        let cached = try await DeviceLogRepository(database: database).devices(includingRemoved: true)
        #expect(cached.first?.type == "heater_cooler")
        await recorder.stop()
    }

    @Test("a device whose cached type was already known is not rewritten")
    func noRewriteWithoutTypeChange() async throws {
        let (database, flowID) = try await Self.database(heaterType: "thermostat")
        let calls = Calls()
        let recorder = await Self.recorder(database) { calls.record($0) }
        await recorder.start()
        try await waitFor("the cache row") {
            try await DeviceLogRepository(database: database).devices(includingRemoved: true).first?.type
                == "heater_cooler"
        }
        await recorder.stop()
        let after = try await Self.capabilities(database, flowID)
        #expect(after.flow == Self.active)
        #expect(after.log == [Self.active])
        #expect(calls.all.isEmpty)
    }

    @Test("the rewrite names the Flows whose actions it changed, once, and none it left alone")
    func reportsRewrittenFlows() async throws {
        let (database, flowID) = try await Self.database(heaterType: "unknown")
        // A Flow on another device with the same legacy slug is not touched and not named.
        let other = try await FlowRepository(database: database).save(Flow(slug: "other", name: "Other", actions: [
            Action(slug: "power", type: .deviceEvent, name: "Power", config: [
                "device_id": "sim:X:Y", "capability": .string(Self.active), "condition": "changed",
            ]),
        ]))
        let calls = Calls()
        let recorder = await Self.recorder(database) { calls.record($0) }
        await recorder.start()
        try await waitFor("the rewrite's report") { !calls.all.isEmpty }
        await recorder.stop()
        #expect(calls.all == [[flowID]])
        let untouched = try await FlowRepository(database: database).flow(id: other.id)
        #expect(untouched?.actions.first?.config["capability"]?.stringValue == Self.active)
    }

    @Test("the launch catch-up compares a retyped device's moved capability under its new slug (finding 8)")
    func catchUpAfterRewrite() async throws {
        // Logged off as `custom(0xB0)` = 0 before the update; the heater is on now.
        let (database, flowID) = try await Self.database(heaterType: "unknown", loggedActive: 0)
        let recorder = await Self.recorder(database)
        await recorder.start()
        try await waitFor("the rewrite and the catch-up row") {
            try await Self.capabilities(database, flowID).log.count == 2
        }
        await recorder.stop()
        let log = try await DeviceLogRepository(database: database).entries(matching: DeviceLogQuery(limit: 100))
        let caughtUp = try #require(log.first { $0.observedAt == Self.now })
        #expect(caughtUp.capability == "on_off")
        #expect(caughtUp.kind == .state)
        #expect(caughtUp.value == true)
        #expect(caughtUp.previous == 0)
        #expect(log.map(\.capability) == ["on_off", "on_off"])
    }

    @Test("the runtime re-registers a rewritten Flow and publishes flowsChangedInStore with its id")
    func runtimePublishesRewrittenFlows() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-legacy-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "sereno.sqlite")
        let flowID: FlowID
        do {
            let seed = try AppDatabase.open(at: url)
            try await Self.seed(seed, heaterType: "unknown")
            var enabled = Self.flow
            enabled.enabled = true
            flowID = try await FlowRepository(database: seed).save(enabled).id
        }
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "sim", devices: [Self.heater])],
            clock: ManualClock(now: Self.now),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        let events = runtime.events()
        let received = Task { () -> [FlowID]? in
            for await event in events {
                if case let .flowsChangedInStore(ids) = event {
                    return ids
                }
            }
            return nil
        }
        await runtime.start()
        let ids = try await withThrowingTaskGroup(of: [FlowID]?.self) { group in
            group.addTask { await received.value }
            group.addTask {
                try await Task.sleep(for: .seconds(5))
                return nil
            }
            defer { group.cancelAll() }
            return try await group.next().flatMap(\.self)
        }
        received.cancel()
        #expect(ids == [flowID], "no flowsChangedInStore within 5 s")
        let stored = try await #require(await runtime.flowRepository).flow(id: flowID)
        #expect(stored?.actions.first?.config["capability"]?.stringValue == "on_off")
        #expect(RuntimeEvent.flowsChangedInStore([flowID]).consoleLine == "flows changed in store count=1")
        await runtime.stop()
    }
}
