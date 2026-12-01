// HomeHubTests — DeviceHub's homes over the two-home SimulatedBackend (ADR 0041 §1, open question 5).

import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

@Suite("DeviceHub homes (ADR 0041 §1)", .timeLimit(.minutes(1)))
struct HomeHubTests {
    static func connected() async -> (DeviceHub, SimulatedBackend) {
        let backend = SimulatedBackend.twoHomes()
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        return (hub, backend)
    }

    @Test("the hub lists both homes with device counts, the primary, and each home's devices")
    func homesAndDevices() async {
        let (hub, _) = await Self.connected()
        let homes = await hub.homes
        #expect(homes.map(\.name) == ["Beach House", "Home A"])
        #expect(homes.map(\.deviceCount) == [3, 3])
        #expect(homes.first?.isAdministrator == false, "Beach House is shared")
        #expect(await hub.primaryHome?.name == "Home A")
        let beach = await hub.devices(in: SimulatedBackend.beachHouse.id)
        #expect(Set(beach.map(\.name)) == ["Living Room Lamp", "Deck Motion", "Porch Thermometer"])
        #expect(beach.allSatisfy { $0.home == SimulatedBackend.beachHouse.ref })
        #expect(await hub.devices(in: nil).count == 6)
        let lamps = await hub.devices().filter { $0.name == "Living Room Lamp" }
        #expect(lamps.count == 2)
        #expect(Set(lamps.compactMap(\.home?.name)) == ["Home A", "Beach House"])
    }

    @Test("a backend without homes reports none; its devices have no home")
    func noHomes() async throws {
        let hub = DeviceHub()
        try await hub.register(SimulatedBackend(devices: [makeDevice(
            id: #require(DeviceID(rawValue: "sim:a:1")),
            capabilities: [.onOff]
        )]))
        await hub.connectAll()
        #expect(await hub.homes.isEmpty)
        #expect(await hub.primaryHome == nil)
        #expect(await hub.devices(in: nil).count == 1)
    }

    @Test("a vanished home is announced as removed, with its devices gone; its return is an added home")
    func removedHome() async throws {
        let (hub, backend) = await Self.connected()
        var changes = await hub.homeChanges().makeAsyncIterator()
        await backend.removeHome(SimulatedBackend.beachHouse.id)
        let removal = try #require(await changes.next())
        #expect(removal.removed == [SimulatedBackend.beachHouse.ref])
        #expect(removal.added.isEmpty)
        #expect(removal.homes.map(\.name) == ["Home A"])
        await backend.setHomes(SimulatedBackend.sampleHomes)
        let back = try #require(await changes.next())
        #expect(back.added == [SimulatedBackend.beachHouse.ref])
        #expect(back.removed.isEmpty)
    }

    @Test("a rename is a change without added or removed homes")
    func rename() async throws {
        let (hub, backend) = await Self.connected()
        var changes = await hub.homeChanges().makeAsyncIterator()
        var renamed = SimulatedBackend.beachHouse
        renamed.name = "Lake House"
        await backend.setHomes([SimulatedBackend.homeA, renamed])
        let change = try #require(await changes.next())
        #expect(change.isMembershipUnchanged)
        #expect(change.homes.map(\.name) == ["Home A", "Lake House"])
    }

    @Test("the simulator reads homes from a fixture: top-level homes and a home id per device")
    func fixtureHomes() async throws {
        let json = """
        {
          "homes": [{ "id": "H1", "name": "Home A", "is_primary": true }, { "id": "H2", "name": "Beach House" }],
          "devices": [
            { "id": "sim:a:1", "backend": "sim", "name": "Living Room Lamp", "type": "light",
              "capabilities": ["on_off"], "reachable": true, "state": {}, "home": "H1" },
            { "id": "sim:b:1", "backend": "sim", "name": "Living Room Lamp", "type": "light",
              "capabilities": ["on_off"], "reachable": true, "state": {}, "home": "H2" },
            { "id": "sim:c:1", "backend": "sim", "name": "Loose", "type": "light",
              "capabilities": ["on_off"], "reachable": true, "state": {} }
          ]
        }
        """
        let backend = try SimulatedBackend(id: "sim", snapshotData: Data(json.utf8))
        let devices = try await backend.devices()
        #expect(devices.first { $0.id.rawValue == "sim:b:1" }?.home?.name == "Beach House")
        #expect(devices.first { $0.id.rawValue == "sim:c:1" }?.home == nil)
        #expect(await HomeInfo.primary(of: backend.homes())?.name == "Home A")
    }
}
