import DeviceKit
import SimulatedBackend
import Testing

@Suite("DeviceKit")
struct DeviceKitTests {
    @Test func backendIDs() {
        #expect(DeviceKit.homeKitBackendID == "homekit")
        #expect(SimulatedBackendModule.backendID == "simulated")
    }
}
