// DeviceReferenceTests — the symbolic `$device.<ref>` parsing and scan (PRD §10).
import FlowEngine
import FlowFormat
import Testing

@Suite("DeviceReference")
struct DeviceReferenceTests {
    @Test func refParsesOnlySymbolicStrings() {
        #expect(DeviceReference.ref(in: .string("$device.living_room_lamp")) == "living_room_lamp")
        #expect(DeviceReference.ref(in: .string("homekit:AAAA:1111")) == nil)
        #expect(DeviceReference.ref(in: .string("$device.")) == nil)
        #expect(DeviceReference.ref(in: .number(1)) == nil)
        #expect(DeviceReference.ref(in: .null) == nil)
    }

    @Test func referencedFindsRefsNestedInArraysAndObjects() {
        let config: [String: JSONValue] = [
            "device_id": "$device.top_level",
            "nested": [
                "device_ids": ["$device.in_array_one", "$device.in_array_two", "not_a_ref"],
                "deeper": ["device_id": "$device.in_object"],
            ],
            "unrelated": 42,
        ]
        let refs = DeviceReference.referenced(in: config)
        #expect(refs == ["top_level", "in_array_one", "in_array_two", "in_object"])
    }

    @Test func referencedIsEmptyForConfigWithoutReferences() {
        let config: [String: JSONValue] = ["method": "GET", "url": "https://example.invalid"]
        #expect(DeviceReference.referenced(in: config).isEmpty)
    }
}
