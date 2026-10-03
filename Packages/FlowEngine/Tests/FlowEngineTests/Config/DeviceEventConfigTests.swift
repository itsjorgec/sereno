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
}
