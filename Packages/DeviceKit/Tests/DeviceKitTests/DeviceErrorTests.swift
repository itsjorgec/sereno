// DeviceErrorTests — error messages carry no values (ADR 0022 §7).

@testable import DeviceKit
import FlowEngine
import Testing

@Suite("DeviceError messages")
struct DeviceErrorTests {
    @Test("invalidValue names the capability and the rule, never the value")
    func invalidValueMessage() {
        let error = DeviceError.invalidValue(.custom("E863F10D-079E-48FF-8F27-9C2605A29F52"), .string("secret-9921"))
        #expect(error.message == "The value is not valid for custom(E863F10D-079E-48FF-8F27-9C2605A29F52).")
        #expect(!error.message.contains("secret-9921"))
        #expect(DeviceError.invalidValue(.brightness, 150).message == "The value is not valid for brightness.")
    }
}
