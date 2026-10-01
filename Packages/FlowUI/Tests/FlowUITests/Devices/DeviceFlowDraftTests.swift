import DeviceKit
import FlowEngine
@testable import FlowUI
import Testing

struct DeviceFlowDraftTests {
    private let lamp = DeviceFixtures.lamp

    @Test func changedTriggerHasNoValueAndPassesTheEngineConfig() throws {
        let draft = DeviceFlowDraft(device: lamp, capability: .onOff)
        #expect(draft.config["value"] == nil)
        #expect(draft.config["device_id"] == .string(lamp.id.rawValue))
        let config = try #require(DeviceEventConfig(config: draft.config))
        #expect(config.condition == .changed)
        #expect(config.capability == "on_off")
    }

    @Test func equalsBooleanParsesOnOff() {
        let draft = DeviceFlowDraft(device: lamp, capability: .onOff, condition: .equals, valueText: "on")
        #expect(draft.value == .bool(true))
        #expect(DeviceEventConfig(config: draft.config)?.value == .bool(true))
    }

    @Test func numericConditionsNeedANumber() {
        var draft = DeviceFlowDraft(device: lamp, capability: .brightness, condition: .greaterThan, valueText: "abc")
        #expect(!draft.isValid)
        draft.valueText = "70"
        #expect(draft.isValid)
        #expect(DeviceEventConfig(config: draft.config)?.value == .number(70))
    }

    @Test func betweenNeedsAnOrderedPair() {
        let capability = Capability.brightness
        #expect(DeviceFlowDraft.parse("10, 20", condition: .between, capability: capability) == .array([10, 20]))
        #expect(DeviceFlowDraft.parse("20, 10", condition: .between, capability: capability) == nil)
        #expect(DeviceFlowDraft.parse("10", condition: .between, capability: capability) == nil)
    }

    @Test func enumerationValuesMustBeKnown() {
        #expect(DeviceFlowDraft.parse("secured", condition: .equals, capability: .lock) == .string("secured"))
        #expect(DeviceFlowDraft.parse("ajar", condition: .equals, capability: .lock) == nil)
    }

    @Test func conditionsDependOnTheValueKind() {
        #expect(DeviceFlowDraft.conditions(for: .brightness).count == DeviceEventConfig.Condition.allCases.count)
        #expect(DeviceFlowDraft.conditions(for: .onOff) == [.changed, .equals])
    }

    @Test func actionAndFlowShape() {
        let draft = DeviceFlowDraft(device: lamp, capability: .brightness, condition: .crossesAbove, valueText: "80")
        let flow = draft.applying(to: Flow(slug: "f", name: "F", enabled: false))
        #expect(flow.actions.count == 1)
        #expect(flow.actions[0].type == .deviceEvent)
        #expect(!flow.enabled)
        #expect(draft.flowName == "Living Room Lamp brightness crosses above 80")
    }

    @Test func defaultsToTheFirstCapability() {
        #expect(DeviceFlowDraft(device: DeviceFixtures.motion).capability == .motion)
    }
}
