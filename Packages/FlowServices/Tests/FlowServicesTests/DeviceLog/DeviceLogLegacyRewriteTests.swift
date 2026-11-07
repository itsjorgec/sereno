import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

/// ADR 0034 §7: a device cached as `unknown` by an older build arrives with its type; the recorder runs the v009
/// rewrite again for it once its cache row is written. Invented devices, Flows and rows only.
@Suite("Device log legacy rewrite on a type change (ADR 0034 §7)")
struct DeviceLogLegacyRewriteTests {
    static let heaterID = DeviceID(backend: "sim", accessory: "HC", service: "S1")
    static let active = "custom(\(HAPCharacteristic.active))"
    static let heater = Device(
        id: heaterID, backend: "sim", name: "Heat Pump", room: "Den", type: .heaterCooler,
        capabilities: [.onOff, .thermostatMode], reachable: true, lastSeen: nil,
        state: ["on_off": true, "thermostat_mode": "heat"]
    )

    /// A database as an older build left it: the heater cached as `unknown`, a Flow and a log row on its Active.
    static func database(heaterType: String) async throws -> (AppDatabase, FlowID) {
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        try await repository.upsertDevices([
            DeviceCacheRow(id: heaterID.rawValue, backend: "sim", name: "Heat Pump", type: heaterType),
        ])
        try await repository.append([DeviceLogEntry(
            deviceID: heaterID.rawValue, capability: active, value: 1, observedAt: DeviceLogFixture.t0
        )])
        let flow = Flow(slug: "heat", name: "Heat", actions: [
            Action(slug: "power", type: .deviceEvent, name: "Power", config: [
                "device_id": .string(heaterID.rawValue), "capability": .string(active), "condition": "changed",
            ]),
        ])
        let saved = try await FlowRepository(database: database).save(flow)
        return (database, saved.id)
    }

    static func recorder(_ database: AppDatabase) async -> DeviceEventRecorder {
        let backend = SimulatedBackend(id: "sim", devices: [heater])
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return DeviceEventRecorder(
            hub: hub, sink: DeviceLogRepository(database: database), database: database,
            clock: ManualClock(now: DeviceLogFixture.t0)
        )
    }

    static func capabilities(_ database: AppDatabase, _ flowID: FlowID) async throws -> (flow: String?, log: [String]) {
        let flow = try await FlowRepository(database: database).flow(id: flowID)
        let log = try await DeviceLogRepository(database: database).entries(matching: DeviceLogQuery(limit: 100))
        return (flow?.actions.first?.config["capability"]?.stringValue, log.map(\.capability))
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
        #expect(after.log == ["on_off"])
        let cached = try await DeviceLogRepository(database: database).devices(includingRemoved: true)
        #expect(cached.first?.type == "heater_cooler")
        await recorder.stop()
    }

    @Test("a device whose cached type was already known is not rewritten")
    func noRewriteWithoutTypeChange() async throws {
        let (database, flowID) = try await Self.database(heaterType: "thermostat")
        let recorder = await Self.recorder(database)
        await recorder.start()
        try await waitFor("the cache row") {
            try await DeviceLogRepository(database: database).devices(includingRemoved: true).first?.type
                == "heater_cooler"
        }
        await recorder.stop()
        let after = try await Self.capabilities(database, flowID)
        #expect(after.flow == Self.active)
        #expect(after.log == [Self.active])
    }
}
