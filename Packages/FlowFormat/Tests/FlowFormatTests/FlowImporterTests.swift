// FlowImporterTests — building a `Flow` from a decoded `.flow.json` document (PRD §10).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("FlowImporter")
struct FlowImporterTests {
    private static let mapping = DeviceMapping(devices: [
        "living_room_motion": "homekit:AAAA-AAAA:1111",
        "living_room_lamp": "homekit:BBBB-BBBB:2222",
    ])

    @Test func importWithMappingResolvesDeviceIDsAndStartsDisabled() throws {
        let document = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))
        let flow = try FlowImporter.flow(from: document, mapping: Self.mapping)

        #expect(flow.enabled == false, "an imported Flow must start disabled until reviewed")
        #expect(flow.version == 1)
        #expect(flow.slug == document.flow.slug)
        #expect(flow.returnAction == document.flow.returnAction)
        #expect(flow.validate().map(\.code) == [.offPathReference], "only the fixture's deliberate warning")

        let motion = try #require(flow.action("motion_detected"))
        #expect(motion.config["device_id"] == .string("homekit:AAAA-AAAA:1111"))

        let lampOn = try #require(flow.action("lamp_on"))
        #expect(lampOn.config["device_id"] == .string("homekit:BBBB-BBBB:2222"))

        let lampOff = try #require(flow.action("lamp_off"))
        #expect(lampOff.config["device_id"] == .string("homekit:BBBB-BBBB:2222"))
    }

    @Test func importWithoutMappingLeavesReferencesSymbolic() throws {
        let document = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))
        let flow = try FlowImporter.flow(from: document)

        let motion = try #require(flow.action("motion_detected"))
        #expect(motion.config["device_id"] == .string("$device.living_room_motion"))
        #expect(flow.validate().map(\.code) == [.offPathReference], "only the fixture's deliberate warning")
    }

    @Test func importAssignsFreshActionIdentities() throws {
        let document = try FlowFormat.decode(Fixtures.data("sample-flow.flow.json"))
        let flow = try FlowImporter.flow(from: document)
        #expect(Set(flow.actions.map(\.id)).count == flow.actions.count)
    }
}
