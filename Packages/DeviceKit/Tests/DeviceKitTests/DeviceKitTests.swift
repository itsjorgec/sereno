import DeviceKit
import SimulatedBackend
import Testing

@Suite("DeviceKit")
struct DeviceKitTests {
    @Test func homeKitBackendID() {
        #expect(DeviceKit.homeKitBackendID == "homekit")
    }

    @Test func simulatedBackendDefaultsToSimulatedID() {
        let backend = SimulatedBackend(devices: [])
        #expect(backend.id == "simulated")
    }

    @Test func simulatedBackendAcceptsACustomID() {
        let backend = SimulatedBackend(id: "sim2", devices: [])
        #expect(backend.id == "sim2")
    }
}
