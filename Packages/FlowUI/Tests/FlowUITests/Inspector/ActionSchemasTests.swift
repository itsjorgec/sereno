// ActionSchemasTests — the generated form against the engine's typed configs (DESIGN §8, ADR 0027 §5, D-11).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector — action schemas")
struct ActionSchemasTests {
    @Test(
        "every type has a form whose keys are exactly the keys its typed config reads",
        arguments: ActionType.allCases
    )
    func keysMatchTypedConfig(type: ActionType) throws {
        let schemaKeys = Set(ActionSchemas.fields(for: type).flatMap(\.writtenKeys))
        let expected = try #require(SchemaFixtures.configKeys[type])
        #expect(schemaKeys == expected)
    }

    @Test("on_error, retry and timeout_seconds never appear in a form (D-11)", arguments: ActionType.allCases)
    func commonKeysStayInTheFooter(type: ActionType) {
        let keys = Set(ActionSchemas.fields(for: type).flatMap(\.writtenKeys))
        #expect(keys.isDisjoint(with: ActionSchemas.commonKeys))
    }

    @Test("a config sampled from the schema decodes with no issues in every mode", arguments: ActionType.allCases)
    func sampledConfigsAreValid(type: ActionType) {
        for config in SchemaFixtures.configs(type) {
            let action = Action(slug: "probe", type: type, name: "Probe", config: config)
            #expect(ActionConfigs.issues(for: action).isEmpty, "\(type.rawValue) \(config)")
        }
    }

    @Test("the defaults alone leave only the required fields to report", arguments: ActionType.allCases)
    func defaultsAreValidValues(type: ActionType) {
        let fields = ActionSchemas.fields(for: type)
        var config: [String: JSONValue] = [:]
        for field in fields where field.defaultValue != nil {
            config[field.key] = field.defaultValue
        }
        let action = Action(slug: "probe", type: type, name: "Probe", config: config)
        let reported = Set(ActionConfigs.issues(for: action).map { InspectorFieldCoding.topLevelKey(of: $0.field) })
        let allowed = Set(fields.filter { $0.isRequired || $0.kind == .template }.flatMap(\.writtenKeys))
        #expect(reported.isSubset(of: allowed), "\(type.rawValue): \(reported.subtracting(allowed))")
    }

    @Test("every schema key is read by the typed config (a wrong value is reported)", arguments: ActionType.allCases)
    func everyKeyIsRead(type: ActionType) {
        let fields = ActionSchemas.fields(for: type)
        for key in Set(fields.map(\.key)).sorted() {
            let name = "\(type.rawValue).\(key)"
            guard !SchemaFixtures.acceptsAnyValue.contains(name) else { continue }
            let rows = fields.filter { $0.key == key }
            let reported = SchemaFixtures.configs(type).contains { base in
                guard rows.contains(where: { ActionSchemas.isVisible($0, config: base, among: fields) }) else {
                    return false
                }
                return SchemaFixtures.probes.contains { probe in
                    var config = base
                    config[key] = probe
                    let action = Action(slug: "probe", type: type, name: "Probe", config: config)
                    return ActionConfigs.issues(for: action).contains {
                        InspectorFieldCoding.topLevelKey(of: $0.field) == key
                    }
                }
            }
            #expect(reported, "\(name) is never reported, so the engine may not read it")
        }
    }

    @Test("every select default is one of its options", arguments: ActionType.allCases)
    func selectDefaultsAreOptions(type: ActionType) {
        for field in ActionSchemas.fields(for: type) {
            guard case let .select(options) = field.kind, let value = field.defaultValue?.stringValue else { continue }
            #expect(options.contains { $0.value == value }, "\(type.rawValue).\(field.key)")
        }
    }

    @Test("row ids are unique within a type", arguments: ActionType.allCases)
    func idsAreUnique(type: ActionType) {
        let ids = ActionSchemas.fields(for: type).map(\.id)
        #expect(Set(ids).count == ids.count)
    }

    @Test("schedule: expression outside solar modes, offset only in solar modes")
    func scheduleModes() {
        func keys(_ mode: String) -> Set<String> {
            Set(ActionSchemas.visibleFields(for: .schedule, config: ["mode": .string(mode)]).map(\.key))
        }
        for mode in ["cron", "interval", "daily_at"] {
            #expect(keys(mode).contains("expression"))
            #expect(!keys(mode).contains("offset_minutes"))
        }
        for mode in ["sunrise", "sunset"] {
            #expect(!keys(mode).contains("expression"))
            #expect(keys(mode).contains("offset_minutes"))
        }
        #expect(Set(ActionSchemas.visibleFields(for: .schedule, config: [:]).map(\.key)).contains("expression"))
    }

    @Test("device event: the value row hides for changed, the default condition")
    func deviceEventValue() {
        let hidden = ActionSchemas.visibleFields(for: .deviceEvent, config: [:]).map(\.key)
        let shown = ActionSchemas.visibleFields(for: .deviceEvent, config: ["condition": "equals"]).map(\.key)
        #expect(!hidden.contains("value"))
        #expect(shown.contains("value"))
    }

    @Test("store: key fields only for upsert")
    func storeKeyFields() {
        #expect(!ActionSchemas.visibleFields(for: .store, config: [:]).map(\.key).contains("key_fields"))
        #expect(ActionSchemas.visibleFields(for: .store, config: ["mode": "upsert"]).map(\.key).contains("key_fields"))
    }

    @Test("HTTP body is a JSON editor for json/form and a multi-line template for raw")
    func httpBodyVariants() throws {
        let json = try #require(ActionSchemas.visibleFields(for: .httpRequest, config: [:]).first { $0.key == "body" })
        let raw = try #require(ActionSchemas.visibleFields(for: .httpRequest, config: ["content_type": "raw"])
            .first { $0.key == "body" })
        #expect(json.kind == .json)
        #expect(raw.kind == .template && raw.isMultiline)
        #expect(InspectorFieldRow.Layout.for(kind: raw.kind) == .stacked)
    }

    @Test("transform template follows the mode: JSON, one expression, or path chips")
    func transformVariants() {
        func kind(_ mode: String) -> FieldKind? {
            ActionSchemas.visibleFields(for: .transform, config: ["mode": .string(mode)])
                .first { $0.key == "template" }?
                .kind
        }
        #expect(kind("build") == .json)
        #expect(kind("extract") == .template)
        #expect(kind("pick") == .list)
    }

    @Test("field kinds map to the DESIGN §8 controls")
    func fieldKinds() throws {
        func field(_ type: ActionType, _ key: String) throws -> FieldSchema {
            try #require(ActionSchemas.fields(for: type).first { $0.key == key })
        }
        #expect(try field(.httpRequest, "url").kind == .template)
        #expect(try field(.httpRequest, "headers").kind == .json)
        #expect(try field(.condition, "rules").kind == .rules)
        #expect(try field(.deviceEvent, "device_id").kind == .device)
        #expect(try field(.deviceAction, "capability").writableOnly)
        #expect(try !field(.deviceEvent, "capability").writableOnly)
        #expect(try field(.deviceAction, "device_id").allowsMultiple)
        #expect(try field(.deviceEvent, "device_id").allowsAnyDevice, "ADR 0032 §2")
        #expect(try !field(.deviceEvent, "device_id").allowsMultiple)
        #expect(try !field(.deviceAction, "device_id").allowsAnyDevice)
        #expect(try field(.delay, "duration").kind == .duration)
        #expect(try field(.sendToFlow, "target_flow").kind == .flow)
        #expect(try field(.webhook, "secret").kind == .credential)
        #expect(try field(.schedule, "days_of_week").listOptions.count == 7)
    }

    @Test("only JSON, rules, templates and Set to leave the inline label column (D-15, D-48, D-91, D-137)")
    func stackedRows() {
        for type in ActionType.allCases {
            for field in ActionSchemas.fields(for: type) {
                let expected = field.kind == .json || field.kind == .rules || field.kind == .capabilityValue
                    || field.kind == .template
                #expect(
                    (InspectorFieldRow.Layout.for(kind: field.kind) != .inline) == expected,
                    "\(type.rawValue).\(field.key)"
                )
            }
        }
    }

    @Test("template-capable rows: templates, JSON documents and rules")
    func templateCapable() {
        for type in ActionType.allCases {
            for field in ActionSchemas.fields(for: type) where field.kind == .template || field.kind == .json {
                #expect(field.isTemplateCapable, "\(type.rawValue).\(field.key)")
            }
        }
        #expect(ActionSchemas.fields(for: .condition).first { $0.key == "rules" }?.isTemplateCapable == true)
    }
}
