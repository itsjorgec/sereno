import DeviceKit
import Foundation
import Testing

@Suite("DeviceID")
struct DeviceIDTests {
    @Test func parsesThreePartRawValue() throws {
        let id = try #require(DeviceID(rawValue: "homekit:ACC-1:SVC-1"))
        #expect(id.backend == "homekit")
        #expect(id.accessory == "ACC-1")
        #expect(id.service == "SVC-1")
        #expect(id.description == "homekit:ACC-1:SVC-1")
    }

    @Test func buildsFromComponents() {
        let id = DeviceID(backend: "homekit", accessory: "acc", service: "svc")
        #expect(id.rawValue == "homekit:acc:svc")
        #expect(id.backend == "homekit")
        #expect(id.accessory == "acc")
        #expect(id.service == "svc")
    }

    @Test(arguments: [
        "",
        "homekit",
        "homekit:acc",
        "homekit:acc:svc:extra",
        ":acc:svc",
        "homekit::svc",
        "homekit:acc:",
    ])
    func rejectsMalformedRawValues(_ raw: String) {
        #expect(DeviceID(rawValue: raw) == nil)
    }

    @Test func codableRoundTripsAsRawString() throws {
        let id = DeviceID(backend: "homekit", accessory: "acc", service: "svc")
        let data = try JSONEncoder().encode(id)
        #expect(String(data: data, encoding: .utf8) == "\"homekit:acc:svc\"")
        let decoded = try JSONDecoder().decode(DeviceID.self, from: data)
        #expect(decoded == id)
    }

    @Test func decodingInvalidStringThrows() {
        let data = Data("\"not-a-device-id\"".utf8)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(DeviceID.self, from: data)
        }
    }
}
