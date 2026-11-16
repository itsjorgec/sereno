import DeviceKit
@testable import SimulatedBackend
import Testing

@Suite("DeviceHub")
struct DeviceHubTests {
    static let simulatedLampID = DeviceID(backend: "simulated", accessory: "acc-1", service: "svc-1")
    static let sim2SensorID = DeviceID(backend: "sim2", accessory: "acc-2", service: "svc-2")

    static func makeHub() async -> DeviceHub {
        let hub = DeviceHub()
        let lamp = makeDevice(
            id: simulatedLampID,
            name: "Lamp",
            capabilities: [.onOff, .brightness],
            state: ["on_off": true, "brightness": 40]
        )
        let sensor = makeDevice(
            id: sim2SensorID,
            name: "Sensor",
            capabilities: [.temperature],
            state: ["temperature": 20]
        )

        await hub.register(SimulatedBackend(id: "simulated", devices: [lamp]))
        await hub.register(SimulatedBackend(id: "sim2", devices: [sensor]))
        return hub
    }

    @Test func connectAllPopulatesTheCombinedDeviceList() async {
        let hub = await Self.makeHub()
        await hub.connectAll()
        let devices = await hub.devices()
        #expect(devices.count == 2)
        #expect(await hub.backendState("simulated") == .connected)
        #expect(await hub.backendState("sim2") == .connected)
    }

    @Test func readAndWriteRouteByBackendPrefix() async throws {
        let hub = await Self.makeHub()
        await hub.connectAll()

        let brightness = try await hub.read(Self.simulatedLampID, .brightness)
        #expect(brightness == 40)

        try await hub.write(Self.simulatedLampID, .brightness, 75)
        let updated = try await hub.read(Self.simulatedLampID, .brightness)
        #expect(updated == 75)

        // sim2's device is untouched by a write against the "simulated" backend.
        let sensorValue = try await hub.read(Self.sim2SensorID, .temperature)
        #expect(sensorValue == 20)
    }

    @Test func lastKnownValueUpdatesAfterAWrite() async throws {
        let hub = await Self.makeHub()
        await hub.connectAll()
        let stream = await hub.events()

        try await hub.write(Self.simulatedLampID, .brightness, 55)

        let event = await firstEvent(in: stream, timeout: .seconds(5)) { event in
            if case .stateChanged(Self.simulatedLampID, .brightness, .number(55), _, _) = event {
                return true
            }
            return false
        }
        #expect(event != nil)
        let lastKnown = await hub.lastKnownValue(Self.simulatedLampID, .brightness)
        #expect(lastKnown == 55)
    }

    @Test func unknownBackendPrefixThrowsBackendNotFound() async throws {
        let hub = await Self.makeHub()
        await hub.connectAll()
        let unknownID = DeviceID(backend: "unknown", accessory: "a", service: "b")
        await #expect(throws: DeviceError.backendNotFound("unknown")) {
            try await hub.read(unknownID, .onOff)
        }
    }

    @Test func hubEventsDeliverToTwoSubscribers() async throws {
        let hub = await Self.makeHub()
        await hub.connectAll()
        let streamA = await hub.events()
        let streamB = await hub.events()

        // Both waits start before the write; the hub pump delivers asynchronously, so each waits up to
        // a deadline (the helper returns as soon as the event arrives) rather than a fixed 100 ms.
        let matches: @Sendable (DeviceEvent) -> Bool = { event in
            if case .stateChanged(Self.simulatedLampID, .brightness, .number(12), _, _) = event {
                return true
            }
            return false
        }
        async let waitA = firstEvent(in: streamA, timeout: .seconds(5), where: matches)
        async let waitB = firstEvent(in: streamB, timeout: .seconds(5), where: matches)
        try await hub.write(Self.simulatedLampID, .brightness, 12)
        let (eventA, eventB) = await (waitA, waitB)
        #expect(eventA != nil)
        #expect(eventB != nil)
    }
}
