// DeviceActionConfigTests — Device Action `mode` (ADR 0033 §1, §3; owner's changes of 2026-11-05).

import FlowEngine
import Testing

@Suite("DeviceActionConfig mode")
struct DeviceActionConfigTests {
    static let setConfig: [String: JSONValue] = ["device_id": "homekit:a:b", "capability": "brightness", "value": 30]

    @Test("a stored config without mode decodes as set, unchanged")
    func defaultMode() throws {
        let config = try #require(DeviceActionConfig(config: Self.setConfig))
        #expect(config.mode == .set)
        #expect(config.deviceIDs == ["homekit:a:b"])
        #expect(!config.isListForm)
        #expect(!config.isAnyDevice)
        #expect(config.value == 30)
        #expect(config.verify)
        #expect(DeviceActionConfig.declaredOutputShape(for: Self.setConfig) == DeviceActionConfig.declaredOutputShape)
    }

    @Test("mode round-trips: set and get decode to their case; an unknown mode is reported")
    func roundTrip() throws {
        for mode in DeviceActionConfig.Mode.allCases {
            var raw = Self.setConfig
            raw["mode"] = .string(mode.rawValue)
            let config = try #require(DeviceActionConfig(config: raw))
            #expect(config.mode == mode)
            #expect(DeviceActionConfig.Mode(rawValue: mode.rawValue) == mode)
        }
        var bad = Self.setConfig
        bad["mode"] = "toggle"
        #expect(ConfigCheck.only(DeviceActionConfig.self, bad)?.field == "mode")
        bad["mode"] = 3
        #expect(ConfigCheck.only(DeviceActionConfig.self, bad)?.message == "expected a string, got number.")
    }

    @Test("get needs no value; value, verify and transition_ms are ignored even when malformed")
    func getIgnoresSetFields() throws {
        let bare: [String: JSONValue] = ["mode": "get", "device_id": "homekit:a:b", "capability": "humidity"]
        #expect(ConfigCheck.isClean(DeviceActionConfig.self, bare))
        var stray = bare
        stray["value"] = 30
        stray["verify"] = "yes"
        stray["transition_ms"] = -5
        let config = try #require(DeviceActionConfig(config: stray))
        #expect(config.value == .null)
        #expect(config.transitionMs == nil)
        // The same strays are reported in set.
        stray["mode"] = "set"
        #expect(ConfigCheck.fields(DeviceActionConfig.self, stray) == ["verify", "transition_ms"])
    }

    @Test("set still requires value")
    func setRequiresValue() {
        let config: [String: JSONValue] = ["device_id": "homekit:a:b", "capability": "on_off"]
        #expect(ConfigCheck.only(DeviceActionConfig.self, config)?.field == "value")
    }

    @Test("\"any\" is valid in get only and is the list form")
    func anyDevice() throws {
        let get: [String: JSONValue] = ["mode": "get", "device_id": "any", "capability": "humidity"]
        let config = try #require(DeviceActionConfig(config: get))
        #expect(config.isAnyDevice)
        #expect(config.isListForm)
        #expect(config.deviceIDs.isEmpty)

        let set: [String: JSONValue] = ["device_id": "any", "capability": "on_off", "value": true]
        let issue = try #require(ConfigCheck.only(DeviceActionConfig.self, set))
        #expect(issue.field == "device_id")
        #expect(issue.message == "\"any\" is only valid in get mode.")
        #expect(DeviceActionConfig(config: set) == nil)
    }

    @Test("device_ids[] of any length is the list form; device_id is the single form")
    func forms() throws {
        let one: [String: JSONValue] = ["mode": "get", "device_ids": ["homekit:a:b"], "capability": "humidity"]
        #expect(try #require(DeviceActionConfig(config: one)).isListForm)
        let single: [String: JSONValue] = ["mode": "get", "device_id": "homekit:a:b", "capability": "humidity"]
        #expect(try !#require(DeviceActionConfig(config: single)).isListForm)
        let empty: [String: JSONValue] = ["mode": "get", "device_ids": [], "capability": "humidity"]
        #expect(ConfigCheck.only(DeviceActionConfig.self, empty)?.message == "must list at least one device.")
        // The raw rule reads a config being edited, even one that does not decode.
        #expect(DeviceActionConfig.isListForm(empty))
        #expect(DeviceActionConfig.isListForm(["device_id": "any"]))
        #expect(!DeviceActionConfig.isListForm(["device_id": "homekit:a:b", "device_ids": .null]))
        #expect(!DeviceActionConfig.isListForm([:]))
    }

    @Test("the declared shape follows the mode and the form")
    func shapes() {
        let single: [String: JSONValue] = ["mode": "get", "device_id": "homekit:a:b", "capability": "humidity"]
        let shape = DeviceActionConfig.declaredOutputShape(for: single)
        #expect(ConfigCheck.keys(shape) == [
            "device", "capability", "capability_name", "value", "value_text", "previous_value", "observed_at", "error",
        ])
        #expect(shape["error"]?["code"] == "string")
        #expect(shape["stale"] == nil)

        for list: [String: JSONValue] in [
            ["mode": "get", "device_id": "any", "capability": "humidity"],
            ["mode": "get", "device_ids": ["homekit:a:b"], "capability": "humidity"],
        ] {
            let readings = DeviceActionConfig.declaredOutputShape(for: list)
            #expect(ConfigCheck.keys(readings) == [
                "capability", "capability_name", "readings", "count", "failed_count", "observed_at",
            ])
            #expect(readings["readings"] == [DeviceActionConfig.readingShape])
        }
        // An unfinished get config still gets the reading shape; set and unknown modes the write shape.
        #expect(DeviceActionConfig.declaredOutputShape(for: ["mode": "get"]) == DeviceActionConfig.readingShape)
        #expect(DeviceActionConfig.declaredOutputShape(for: ["mode": "toggle"]) == DeviceActionConfig
            .declaredOutputShape)
    }

    @Test("ActionConfigs.declaredOutputShape(for: action) is config-aware for Device Action, static for the rest")
    func dispatch() {
        let get = Action(
            slug: "get_humidity",
            type: .deviceAction,
            name: "Get humidity",
            config: ["mode": "get", "device_id": "any", "capability": "humidity"]
        )
        #expect(ActionConfigs.declaredOutputShape(for: get) == DeviceActionConfig.readingsShape)
        let set = Action(slug: "set_light", type: .deviceAction, name: "Set light", config: Self.setConfig)
        #expect(ActionConfigs.declaredOutputShape(for: set) == ActionConfigs.declaredOutputShape(for: .deviceAction))
        for type in ActionType.allCases where type != .deviceAction {
            let action = Action(slug: "a", type: type, name: "A", config: [:])
            #expect(ActionConfigs.declaredOutputShape(for: action) == ActionConfigs.declaredOutputShape(for: type))
        }
    }
}
