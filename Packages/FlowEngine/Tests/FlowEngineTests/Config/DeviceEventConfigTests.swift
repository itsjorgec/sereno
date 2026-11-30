// DeviceEventConfigTests — the Device Event trigger's declared output shape (PRD §7.1 T1, D-44).

import FlowEngine
import Testing

@Suite("DeviceEventConfig declared output shape (D-44)")
struct DeviceEventConfigTests {
    @Test("the shape lists the payload keys, with the name and text keys as string leaves")
    func declaredShape() {
        let shape = DeviceEventConfig.declaredOutputShape
        #expect(ConfigCheck.keys(shape) == [
            "device", "capability", "capability_name", "value", "value_text", "previous_value",
            "previous_value_text", "changed_at",
        ])
        for key in ["capability_name", "value_text", "previous_value_text"] {
            #expect(shape[key] == "string", Comment(rawValue: key))
        }
    }

    @Test("templates over the new keys resolve against the declared shape; their sub-paths do not")
    func templatesResolve() {
        let scope = TemplateScope(upstream: ["lamp"], shapes: ["lamp": DeviceEventConfig.declaredOutputShape])
        for source in [
            "{{ lamp.device.name }} is now {{ lamp.value_text }}",
            "Was {{ lamp.previous_value_text }} · {{ lamp.capability_name }}",
        ] {
            #expect(Template.validate(source, scope: scope).isEmpty, Comment(rawValue: source))
        }
        #expect(Template.validate("{{ lamp.value_text.x }}", scope: scope).count == 1)
    }

    // MARK: - device_id "any" (ADR 0032 §2)

    @Test("device_id \"any\" decodes with no issues and matches any device")
    func anyDeviceDecodes() throws {
        let config: [String: JSONValue] = ["device_id": "any", "capability": "humidity"]
        #expect(DeviceEventConfig.issues(in: config).isEmpty)
        let decoded = try #require(DeviceEventConfig(config: config))
        #expect(decoded.deviceID == DeviceEventConfig.anyDevice)
        #expect(decoded.matchesAnyDevice)
        #expect(DeviceEventConfig(config: ["device_id": "homekit:A:B", "capability": "humidity"])?
            .matchesAnyDevice == false)
    }

    @Test("\"any\" still requires a capability; an empty device id is still rejected")
    func anyDeviceStillValidates() {
        #expect(DeviceEventConfig.issues(in: ["device_id": "any"]).map(\.field) == ["capability"])
        #expect(DeviceEventConfig.issues(in: ["device_id": "", "capability": "humidity"]).map(\.field) == ["device_id"])
        #expect(DeviceEventConfig.issues(in: ["capability": "humidity"]).map(\.field) == ["device_id"])
        #expect(DeviceEventConfig(config: ["device_id": "", "capability": "humidity"]) == nil)
    }

    @Test("ignore_flow_writes defaults to false, so an older document decodes unchanged (ADR 0040 §7)")
    func ignoreFlowWritesDefaultsOff() throws {
        let config: [String: JSONValue] = ["device_id": "homekit:A:B", "capability": "on_off"]
        #expect(DeviceEventConfig.issues(in: config).isEmpty)
        #expect(try #require(DeviceEventConfig(config: config)).ignoreFlowWrites == false)
    }

    @Test("ignore_flow_writes true and false decode; a non-boolean is an issue on that field")
    func ignoreFlowWritesDecodes() throws {
        var config: [String: JSONValue] = ["device_id": "homekit:A:B", "capability": "on_off"]
        config["ignore_flow_writes"] = true
        #expect(try #require(DeviceEventConfig(config: config)).ignoreFlowWrites)
        config["ignore_flow_writes"] = false
        #expect(try #require(DeviceEventConfig(config: config)).ignoreFlowWrites == false)
        config["ignore_flow_writes"] = "yes"
        #expect(DeviceEventConfig.issues(in: config).map(\.field) == ["ignore_flow_writes"])
        #expect(DeviceEventConfig(config: config) == nil)
    }
}
