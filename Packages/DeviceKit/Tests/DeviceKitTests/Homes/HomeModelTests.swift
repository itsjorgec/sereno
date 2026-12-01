// HomeModelTests — homes as values (ADR 0041 §1): HomeInfo order and primary, the HomeKit session's homes and device
// homes, health. Invented names only.

import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Homes: model and HomeKit session (ADR 0041 §1)")
struct HomeModelTests {
    static let homeA = HomeInfo(id: HomeID("HA"), name: "Home A")
    static let beach = HomeInfo(id: HomeID("HB"), name: "Beach House")
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600)

    static func plug(_ uuid: String, home: HomeInfo?, name: String = "Living Room Lamp") -> HAPAccessorySnapshot {
        HAPAccessorySnapshot(
            uuid: uuid,
            name: name,
            room: "Living Room",
            services: [HAPServiceSnapshot(uuid: "S-\(uuid)", typeUUID: HAPService.outlet, characteristics: [
                HAPCharacteristicSnapshot(typeUUID: HAPCharacteristic.on, value: false, isWritable: true),
            ])],
            homeID: home?.id,
            homeName: home?.name
        )
    }

    @Test("homes sort by name then id; the primary is the one flagged, else the first by name")
    func orderAndPrimary() {
        let twin = HomeInfo(id: HomeID("HC"), name: "Beach House")
        #expect(HomeInfo.sorted([Self.homeA, twin, Self.beach]).map(\.id) == [HomeID("HB"), HomeID("HC"), HomeID("HA")])
        #expect(HomeInfo.primary(of: []) == nil)
        #expect(HomeInfo.primary(of: [Self.homeA, Self.beach])?.id == Self.beach.id)
        var flagged = Self.homeA
        flagged.isPrimary = true
        #expect(HomeInfo.primary(of: [flagged, Self.beach])?.id == Self.homeA.id)
        var alsoFlagged = Self.beach
        alsoFlagged.isPrimary = true
        #expect(HomeInfo.primary(of: [flagged, alsoFlagged])?.id == Self.beach.id, "two flagged count as none")
    }

    @Test("a mapped device carries its accessory's home; a snapshot without one gives none")
    func deviceHome() throws {
        let device = try #require(HomeKitMapping.devices(from: Self.plug("A", home: Self.beach)).first)
        #expect(device.home == HomeRef(id: HomeID("HB"), name: "Beach House"))
        #expect(HomeKitMapping.devices(from: Self.plug("B", home: nil)).first?.home == nil)
    }

    @Test("the session counts devices per home, keeps empty homes, and lists them in health")
    func sessionHomes() {
        var session = HomeKitSession()
        _ = session.handle(.authorizationChanged(.authorized))
        let empty = HomeInfo(id: HomeID("HE"), name: "Cabin")
        _ = session.handle(.homesUpdated(
            [Self.plug("A", home: Self.homeA), Self.plug("B", home: Self.beach), Self.plug("C", home: Self.beach)],
            homes: [Self.homeA, Self.beach, empty],
            at: Self.t0
        ))
        #expect(session.homes.map(\.name) == ["Beach House", "Cabin", "Home A"])
        #expect(session.homes.map(\.deviceCount) == [2, 0, 1])
        #expect(session.health.homes.map(\.name) == ["Beach House", "Cabin", "Home A"])
        #expect(session.health.homeName == "Beach House, Cabin, Home A")
    }

    @Test("a renamed home re-announces its devices (deviceAdded), never as a state change")
    func renameReannounces() throws {
        var session = HomeKitSession()
        _ = session.handle(.authorizationChanged(.authorized))
        _ = session.handle(.homesUpdated([Self.plug("A", home: Self.beach)], homes: [Self.beach], at: Self.t0))
        let renamed = HomeInfo(id: HomeID("HB"), name: "Lake House")
        let effects = session.handle(.homesUpdated([Self.plug("A", home: renamed)], homes: [renamed], at: Self.t0))
        let device = try #require(HomeKitMapping.devices(from: Self.plug("A", home: renamed)).first)
        #expect(effects.contains(.emit([.deviceAdded(device)])))
        #expect(session.health.homeName == "Lake House")
    }

    @Test("health keeps an explicit name, derives one from homes otherwise, and decodes without homes")
    func healthCompatibility() throws {
        let explicit = HomeKitHealth(state: .connected, authorization: .authorized, homeName: "Home")
        #expect(explicit.homeName == "Home")
        #expect(explicit.homes.isEmpty)
        let derived = HomeKitHealth(state: .connected, authorization: .authorized, homes: [Self.homeA.ref])
        #expect(derived.homeName == "Home A")
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(derived)) as? [String: Any])
        json["homes"] = nil
        let old = try JSONDecoder().decode(HomeKitHealth.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.homes.isEmpty)
        #expect(old.homeName == "Home A")
    }

    @Test("a device's home is not coded, like its hardware")
    func homeNotCoded() throws {
        let device = try #require(HomeKitMapping.devices(from: Self.plug("A", home: Self.beach)).first)
        let data = try JSONEncoder().encode(device)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(!text.contains("Beach House"))
        #expect(try JSONDecoder().decode(Device.self, from: data).home == nil)
    }
}
