import DeviceKit
import Foundation
@testable import SimulatedBackend
import Testing

@Suite("SimulatedBackend")
struct SimulatedBackendTests {
    static let lampID = DeviceID(
        backend: "homekit",
        accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000002",
        service: "00000043-0000-1000-8000-0026BB765291"
    )
    static let motionID = DeviceID(
        backend: "homekit",
        accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000001",
        service: "00000085-0000-1000-8000-0026BB765291"
    )
    static let humidifierID = DeviceID(
        backend: "homekit",
        accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000013",
        service: "000000BD-0000-1000-8000-0026BB765291"
    )

    static func loadFixtureData() throws -> Data {
        let url = try #require(Bundle.module.url(
            forResource: "devices",
            withExtension: "json",
            subdirectory: "Resources"
        ))
        return try Data(contentsOf: url)
    }

    static func makeBackend() throws -> SimulatedBackend {
        try SimulatedBackend(snapshotData: loadFixtureData())
    }

    @Test func loadsFourteenDevicesFromFixture() async throws {
        let backend = try Self.makeBackend()
        try await backend.connect()
        let devices = try await backend.devices()
        #expect(devices.count == 14)
    }

    @Test func readsLampBrightness() async throws {
        let backend = try Self.makeBackend()
        let value = try await backend.read(Self.lampID, .brightness)
        #expect(value == 60)
    }

    @Test func writeBrightnessReadsBackAndEmitsStateChanged() async throws {
        let backend = try Self.makeBackend()
        let stream = backend.events

        try await backend.write(Self.lampID, .brightness, 30)

        let readBack = try await backend.read(Self.lampID, .brightness)
        #expect(readBack == 30)

        let event = await firstEvent(in: stream) { event in
            if case .stateChanged(Self.lampID, .brightness, _, _, _) = event {
                return true
            }
            return false
        }
        guard case let .stateChanged(_, _, value, previous, _) = event else {
            Issue.record("Expected a stateChanged event for the lamp's brightness")
            return
        }
        #expect(value == 30)
        #expect(previous == 60)
    }

    @Test func writingBrightnessAboveZeroTurnsOnOffOn() async throws {
        let backend = try Self.makeBackend()
        let bedroomLampID = DeviceID(
            backend: "homekit",
            accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000010",
            service: "00000043-0000-1000-8000-0026BB765291"
        )
        try await backend.write(bedroomLampID, .brightness, 45)
        let onOff = try await backend.read(bedroomLampID, .onOff)
        #expect(onOff == true)
    }

    @Test func writeToNonWritableCapabilityThrowsNotWritable() async throws {
        let backend = try Self.makeBackend()
        await #expect(throws: DeviceError.notWritable(.motion)) {
            try await backend.write(Self.motionID, .motion, true)
        }
    }

    @Test func writeToUnreachableDeviceThrowsUnreachable() async throws {
        let backend = try Self.makeBackend()
        do {
            try await backend.write(Self.humidifierID, .onOff, true)
            Issue.record("Expected DeviceError.unreachable")
        } catch let error as DeviceError {
            #expect(error == .unreachable(Self.humidifierID))
            #expect(error.code == "device_unreachable")
        }
    }

    @Test func twoSubscribersBothReceiveTheSameEvent() async throws {
        let backend = try Self.makeBackend()
        let streamA = backend.events
        let streamB = backend.events

        try await backend.write(Self.lampID, .brightness, 10)

        let eventA = await firstEvent(in: streamA) { event in
            if case .stateChanged(Self.lampID, .brightness, .number(10), _, _) = event {
                return true
            }
            return false
        }
        let eventB = await firstEvent(in: streamB) { event in
            if case .stateChanged(Self.lampID, .brightness, .number(10), _, _) = event {
                return true
            }
            return false
        }
        #expect(eventA != nil)
        #expect(eventB != nil)
    }
}
