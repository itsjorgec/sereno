import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// ADR 0037 §3: the simulator writes a custom characteristic the hub let through (a Writable alias that accepts the
/// value), and keeps refusing one the fixture marks read-only (HomeKit's flag).
@Suite("SimulatedBackend and capability aliases (ADR 0037 §3)", .timeLimit(.minutes(1)))
struct SimulatedBackendAliasTests {
    static let consumption = Capability.custom(AliasFixture.consumption)
    static let alias = AliasFixture.number(
        AliasFixture.consumption, "Consumption", unit: "W", min: 0, max: 3000, writable: true
    )

    @Test("a Writable Number alias written through the hub: stored, announced, and the device event names the alias")
    func writableCustom() async throws {
        let hub = try await ExecutorFixture.fixtureHub()
        await hub.setCapabilityAliases(CapabilityAliasTable([Self.alias]))
        let recorder = FireRecorder()
        let source = DeviceEventSource(hub: hub, clock: ManualClock(now: ExecutorFixture.t0)) {
            await recorder.record($0)
        }
        try await source.register(
            flowID: FlowID(), actionID: ActionID(), slug: "watch",
            config: [
                "device_id": .string(AliasFixture.tvPlugID.rawValue),
                "capability": .string(Self.consumption.stringValue),
                "condition": "changed",
            ]
        )
        await source.start()
        let events = await hub.events()

        #expect(try await hub.write(AliasFixture.tvPlugID, Self.consumption, 55.5) == 55.5)

        let notified = await firstEvent(in: events, timeout: .seconds(1)) { event in
            if case .stateChanged(AliasFixture.tvPlugID, Self.consumption, 55.5, 42.6, _) = event {
                return true
            }
            return false
        }
        #expect(notified != nil)
        #expect(try await hub.read(AliasFixture.tvPlugID, Self.consumption) == 55.5)
        await recorder.waitUntil("the custom's change fires the trigger") { $0.count == 1 }
        let event = try #require(await recorder.fires.first?.event)
        #expect(event["capability_name"] == "Consumption")
        #expect(event["value_text"] == "55.5 W")
        #expect(event["previous_value"] == 42.6)
        await source.stop()
    }

    @Test("a custom the fixture marks read-only is refused by the backend itself")
    func readOnlyCustom() async throws {
        let snapshot = try JSONDecoder().decode(
            DeviceSnapshot.self, from: SimulatedBackendTests.loadFixtureData()
        )
        var plug = try #require(snapshot.devices.first { $0.id == AliasFixture.tvPlugID })
        plug.readOnlyCapabilities = [Self.consumption]
        let backend = SimulatedBackend(id: "homekit", devices: [plug])
        await #expect(throws: DeviceError.notWritable(Self.consumption)) {
            try await backend.write(AliasFixture.tvPlugID, Self.consumption, 10)
        }
        #expect(try await backend.read(AliasFixture.tvPlugID, Self.consumption) == 42.6)
    }

    private struct DeviceSnapshot: Decodable {
        let devices: [Device]
    }
}
