// TriggerConfigTests — Device Event and Webhook configs (PRD §7.1 T1, T3).

import FlowEngine
import Testing

@Suite("Trigger configs")
struct TriggerConfigTests {
    private static let device: [String: JSONValue] = ["device_id": "homekit:A:B", "capability": "brightness"]

    private static func deviceEvent(_ extra: [String: JSONValue]) -> [String: JSONValue] {
        device.merging(extra) { _, new in new }
    }

    // MARK: - Device Event

    @Test("Device Event: the sample trigger decodes; defaults fill the rest")
    func deviceEventDecodes() throws {
        let sample = try #require(DeviceEventConfig(config: [
            "device_id": .string(SampleFlow.motionDeviceID), "capability": "motion", "condition": "equals",
            "value": true, "debounce_ms": 0, "only_if_changed": true,
        ]))
        #expect(sample.deviceID == SampleFlow.motionDeviceID)
        #expect(sample.capability == "motion")
        #expect(sample.condition == .equals)
        #expect(sample.value == true)
        let defaults = try #require(DeviceEventConfig(config: Self.device))
        #expect(defaults.condition == .changed)
        #expect(defaults.value == nil)
        #expect(defaults.debounceMs == 0)
        #expect(defaults.onlyIfChanged)
        #expect(DeviceEventConfig(config: Self.deviceEvent(["value": 3]))?.value == nil, "changed ignores value")
        #expect(DeviceEventConfig.actionType == .deviceEvent)
    }

    @Test("Device Event: value per condition")
    func deviceEventValues() {
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "greater_than", "value": 70])
        ))
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "crosses_below", "value": 1])
        ))
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "less_than", "value": "{{ x }}"])
        ))
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "between", "value": [10, 20]])
        ))
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "between", "value": "{{ r }}"])
        ))
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "crosses_above", "value": 5])
        ))

        let text = ConfigCheck.only(
            DeviceEventConfig.self,
            Self.deviceEvent(["condition": "greater_than", "value": "hi"])
        )
        #expect(text?.field == "value")
        #expect(text?.message == "expected a number for \"greater_than\", got string.")
        #expect(ConfigCheck.only(DeviceEventConfig.self, Self.deviceEvent(["condition": "equals"]))?.message
            == "is required.")
        #expect(ConfigCheck.fields(DeviceEventConfig.self, Self.deviceEvent(["condition": "less_than"])) == ["value"])
        #expect(ConfigCheck.fields(DeviceEventConfig.self, Self.deviceEvent(["condition": "between"])) == ["value"])
        let single = ConfigCheck.only(DeviceEventConfig.self, Self.deviceEvent(["condition": "between", "value": 5]))
        #expect(single?.message == "expected a [low, high] pair of numbers for \"between\".")
        let reversed = ConfigCheck.only(
            DeviceEventConfig.self, Self.deviceEvent(["condition": "between", "value": [20, 10]])
        )
        #expect(reversed?.message == "the low bound must not exceed the high bound.")
        #expect(ConfigCheck.fields(
            DeviceEventConfig.self, Self.deviceEvent(["condition": "between", "value": [1, "b"]])
        ) == ["value"])
    }

    @Test("Device Event: required keys, types and enum values")
    func deviceEventIssues() {
        #expect(ConfigCheck.fields(DeviceEventConfig.self, [:]) == ["device_id", "capability"])
        #expect(ConfigCheck.fields(DeviceEventConfig.self, ["device_id": .null, "capability": ""]) == [
            "device_id", "capability",
        ])
        #expect(ConfigCheck.fields(DeviceEventConfig.self, Self.deviceEvent([
            "condition": "flips", "debounce_ms": -1, "only_if_changed": "no",
        ])) == ["condition", "debounce_ms", "only_if_changed"])
        #expect(ConfigCheck.deviceEventMessage(Self.deviceEvent(["debounce_ms": -1])) == "must be at least 0, got -1.")
        #expect(ConfigCheck
            .deviceEventMessage(Self.deviceEvent(["debounce_ms": 1.5])) == "expected a whole number, got number.")
        #expect(ConfigCheck.deviceEventMessage(["device_id": 4, "capability": "x"]) == "expected a string, got number.")
        #expect(DeviceEventConfig(config: [:]) == nil)
    }

    @Test("Device Event: declared output shape (PRD §7.1 T1 Emits)")
    func deviceEventShape() {
        let shape = DeviceEventConfig.declaredOutputShape
        #expect(ConfigCheck.keys(shape) == [
            "device", "capability", "capability_name", "value", "value_text", "previous_value",
            "previous_value_text", "changed_at",
        ])
        #expect(ConfigCheck.keys(shape["device"] ?? .null) == ["home", "id", "name", "room", "type"])
    }

    // MARK: - Webhook

    @Test("Webhook: decodes with defaults")
    func webhookDecodes() throws {
        let full = try #require(WebhookConfig(config: [
            "path": "garage/door-open_v1.2~x", "secret": "garage_hook", "methods": ["POST", "PUT"],
            "respond_with": "wait for flow result",
        ]))
        #expect(full.path == "garage/door-open_v1.2~x")
        #expect(full.secret == "garage_hook")
        #expect(full.methods == [.post, .put])
        #expect(full.respondWith == .waitForResult)
        let minimal = try #require(WebhookConfig(config: ["path": "leak"]))
        #expect(minimal.methods == [.post])
        #expect(minimal.respondWith == .immediately)
        #expect(minimal.secret == nil)
        #expect(WebhookConfig.actionType == .webhook)
    }

    @Test("Webhook: issues")
    func webhookIssues() {
        #expect(ConfigCheck.fields(WebhookConfig.self, [:]) == ["path"])
        let path = ConfigCheck.only(WebhookConfig.self, ["path": "a b?"])
        #expect(path?.field == "path")
        #expect(path?.message.hasPrefix("may contain only") == true)
        #expect(ConfigCheck.fields(WebhookConfig.self, ["path": "x", "methods": ["post", 3]]) == [
            "methods[0]", "methods[1]",
        ])
        #expect(ConfigCheck.only(WebhookConfig.self, ["path": "x", "methods": []])?.message
            == "must list at least one method.")
        #expect(ConfigCheck.fields(WebhookConfig.self, ["path": "x", "respond_with": "later", "secret": 1]) == [
            "secret", "respond_with",
        ])
    }

    @Test("Webhook: declared output shape (PRD §7.1 T3 Emits)")
    func webhookShape() {
        #expect(ConfigCheck.keys(WebhookConfig.declaredOutputShape) == [
            "method", "path", "headers", "query", "body", "received_at",
        ])
        #expect(WebhookConfig.declaredOutputShape["body"] == "any")
    }
}

extension ConfigCheck {
    /// The message of the single Device Event issue in `config`.
    static func deviceEventMessage(_ config: [String: JSONValue]) -> String? {
        only(DeviceEventConfig.self, config)?.message
    }
}
