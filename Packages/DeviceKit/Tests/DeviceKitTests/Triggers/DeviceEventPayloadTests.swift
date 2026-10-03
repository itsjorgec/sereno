import DeviceKit
import FlowEngine
import Testing

@Suite("Device Event payload names and text (D-44)")
struct DeviceEventPayloadTests {
    typealias Fix = TriggerFixture

    @Test("an on_off change carries capability_name, value_text and previous_value_text")
    func onOffChange() async throws {
        let harness = try await TriggerHarness.make()
        try await harness.register(["device_id": .string(Fix.lampID.rawValue), "capability": "on_off"])
        await harness.change(Fix.lampID, .onOff, false)
        await harness.change(Fix.lampID, .onOff, true)
        let fires = await harness.settle()
        let fire = try #require(fires.last)
        #expect(fire.event["capability"] == "on_off")
        #expect(fire.event["capability_name"] == "On / off")
        #expect(fire.event["value"] == true)
        #expect(fire.event["value_text"] == "On")
        #expect(fire.event["previous_value"] == false)
        #expect(fire.event["previous_value_text"] == "Off")
    }

    @Test("previous_value_text is the placeholder when there is no previous value")
    func noPrevious() async throws {
        let harness = try await TriggerHarness.make(temperature: nil)
        try await harness.register(["device_id": .string(Fix.sensorID.rawValue), "capability": "temperature"])
        await harness.change(Fix.sensorID, .temperature, 21.34)
        let fire = try #require(await harness.settle().first)
        #expect(fire.event["previous_value"] == .null)
        #expect(fire.event["previous_value_text"] == "—")
        #expect(fire.event["value_text"] == "21.3 °C")
        #expect(fire.event["capability_name"] == "Temperature")
    }
}
