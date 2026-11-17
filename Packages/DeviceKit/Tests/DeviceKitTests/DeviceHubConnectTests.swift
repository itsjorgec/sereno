import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// A backend whose `connect()` waits on a shared latch, standing in for HomeKit's slow first connect.
private struct LatchedBackend: DeviceBackend {
    let id: String
    let latch: Latch

    var events: AsyncStream<DeviceEvent> {
        AsyncStream { $0.finish() }
    }

    func connect() async throws {
        await latch.wait()
    }

    func devices() async throws -> [Device] {
        []
    }

    func read(_ device: DeviceID, _: Capability) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }

    func write(_ device: DeviceID, _: Capability, _: JSONValue) async throws -> JSONValue {
        throw DeviceError.deviceNotFound(device)
    }
}

/// `connectAll()` connects every backend at once, so a slow one never holds back the others (PRD §12).
@Suite("DeviceHub: connecting several backends", .timeLimit(.minutes(1)))
struct DeviceHubConnectTests {
    @Test("every backend is inside connect() at the same time")
    func backendsConnectConcurrently() async throws {
        let latch = Latch()
        let hub = DeviceHub()
        for id in ["a", "b", "c"] {
            await hub.register(LatchedBackend(id: id, latch: latch))
        }
        let connect = Task<Void, any Error> { await hub.connectAll() }
        await eventually("all three backends inside connect()") { await latch.arrivals == 3 }
        let together = await latch.arrivals
        await latch.release()
        try await value(of: connect, "connectAll")
        #expect(together == 3)
        for id in ["a", "b", "c"] {
            #expect(await hub.backendState(id) == .connected)
        }
    }

    @Test("a backend registered after a slow one connects, lists its devices and pumps its events meanwhile")
    func slowBackendDoesNotHoldBackTheOthers() async throws {
        let sensorID = DeviceID(backend: "sim", accessory: "sensor", service: "1")
        let sensor = makeDevice(id: sensorID, type: .sensor, capabilities: [.temperature], state: ["temperature": 20])
        let latch = Latch()
        let sim = SimulatedBackend(id: "sim", devices: [sensor])
        let hub = DeviceHub()
        await hub.register(LatchedBackend(id: "slow", latch: latch))
        await hub.register(sim)
        let connect = Task<Void, any Error> { await hub.connectAll() }
        await eventually("sim connected while slow is still connecting") {
            await hub.backendState("sim") == .connected
        }
        await sim.simulate(.stateChanged(
            device: sensorID, capability: .temperature, value: 24, previous: 20, at: Date()
        ))
        await eventually("sim's change in the hub's cache") {
            await hub.device(sensorID)?.value(of: .temperature) == 24
        }
        let pumped = await hub.device(sensorID)?.value(of: .temperature) == 24
        let slowState = await hub.backendState("slow")
        await latch.release()
        try await value(of: connect, "connectAll")
        #expect(pumped)
        #expect(slowState == .disconnected)
        #expect(await hub.backendState("slow") == .connected)
    }
}
