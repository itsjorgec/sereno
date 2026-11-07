import DeviceKit
import Foundation
import Testing

@Suite("Device fixture decoding")
struct DeviceTests {
    /// The 19-device fixture (PRD §14; `mockups/shared/sample-flow.js` `DEVICES` plus the five ADR 0034 devices),
    /// embedded here
    /// because `Fixtures/devices.json` lands on another branch.
    static func loadFixtureDevices() throws -> [Device] {
        struct Snapshot: Decodable { let devices: [Device] }
        let url = try #require(Bundle.module.url(
            forResource: "devices",
            withExtension: "json",
            subdirectory: "Resources"
        ))
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(Snapshot.self, from: data).devices
    }

    @Test func decodesAllNineteenDevices() throws {
        let devices = try Self.loadFixtureDevices()
        #expect(devices.count == 19)
    }

    @Test func decodesRoomsAndTypes() throws {
        let devices = try Self.loadFixtureDevices()
        let lamp = try #require(devices.first { $0.name == "Living Room Lamp" })
        #expect(lamp.room == "Living Room")
        #expect(lamp.type == .light)
        #expect(lamp.capabilities == [.onOff, .brightness, .colorTemperature])
        #expect(lamp.value(of: .brightness) == 60)
        #expect(lamp.reachable)
    }

    @Test func decodesHumidifierThresholdAndUnreachableState() throws {
        let devices = try Self.loadFixtureDevices()
        let humidifier = try #require(devices.first { $0.name == "Nursery Humidifier" })
        #expect(humidifier.type == .humidifier)
        #expect(humidifier.capabilities.contains(.humidifierThreshold))
        #expect(humidifier.value(of: .humidifierThreshold) == 45)
        #expect(!humidifier.reachable)
        #expect(humidifier.value(of: .onOff) == .null)
    }

    @Test func decodesLastSeenDates() throws {
        let devices = try Self.loadFixtureDevices()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        let lamp = try #require(devices.first { $0.name == "Living Room Lamp" })
        let lastSeen = try #require(lamp.lastSeen)
        let expected = try #require(formatter.date(from: "2026-09-18T19:42:08-05:00"))
        #expect(lastSeen == expected)

        let humidifier = try #require(devices.first { $0.name == "Nursery Humidifier" })
        let humidifierLastSeen = try #require(humidifier.lastSeen)
        let expectedHumidifier = try #require(formatter.date(from: "2026-09-16T03:12:44-05:00"))
        #expect(humidifierLastSeen == expectedHumidifier)
    }

    @Test func decodesHSBObjectState() throws {
        let devices = try Self.loadFixtureDevices()
        let bedroomLamp = try #require(devices.first { $0.name == "Bedroom Lamp" })
        let hsb = try #require(bedroomLamp.value(of: .colorHSB)?.objectValue)
        #expect(hsb["h"] == 30)
        #expect(hsb["s"] == 20)
        #expect(hsb["b"] == 0)
    }
}
