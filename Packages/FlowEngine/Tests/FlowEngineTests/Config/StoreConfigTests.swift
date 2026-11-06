// StoreConfigTests — Store `each` (ADR 0033 §4); the rest of Store is in ActionConfigTests.

import FlowEngine
import Testing

@Suite("StoreConfig each")
struct StoreConfigTests {
    private static let sampler: [String: JSONValue] = [
        "table": "humidity", "each": "{{ get_humidity.readings }}",
        "row": ["device_id": "{{ item.device.id }}", "value": "{{ item.value | round: 1 }}"],
    ]

    @Test("each is absent by default, and null or blank text reads as absent")
    func defaultIsAbsent() throws {
        let plain = try #require(StoreConfig(config: ["table": "t", "row": "{{ build_reading }}"]))
        #expect(plain.each == nil)
        for cleared: JSONValue in [nil, "", "   "] {
            let config = try #require(StoreConfig(config: ["table": "t", "row": [:], "each": cleared]))
            #expect(config.each == nil)
        }
    }

    @Test("each decodes as its raw template, in both modes, and the raw config is left as written")
    func decodes() throws {
        let insert = try #require(StoreConfig(config: Self.sampler))
        #expect(insert.each == TemplateField(raw: "{{ get_humidity.readings }}"))
        #expect(insert.mode == .insert)
        #expect(insert.row == Self.sampler["row"])

        var upsertConfig = Self.sampler
        upsertConfig["mode"] = "upsert"
        upsertConfig["key_fields"] = ["device_id"]
        let upsert = try #require(StoreConfig(config: upsertConfig))
        #expect(upsert.each?.raw == "{{ get_humidity.readings }}")
        #expect(upsert.keyFields == ["device_id"])
        #expect(StoreConfig.issues(in: upsertConfig).isEmpty)
    }

    @Test("each must be one {{ expression }}", arguments: [
        JSONValue.string("get_humidity.readings"),
        "rows: {{ get_humidity.readings }}",
        "{{ a }}{{ b }}",
    ])
    func notSingleExpression(each: JSONValue) {
        var config = Self.sampler
        config["each"] = each
        #expect(ConfigCheck.only(StoreConfig.self, config) == ConfigIssue(
            field: "each",
            message: "expected a single {{ expression }} that gives an array, such as {{ get_humidity.readings }}."
        ))
        #expect(StoreConfig(config: config) == nil)
    }

    @Test("each of another JSON type is a type issue")
    func wrongType() {
        var config = Self.sampler
        config["each"] = ["a"]
        #expect(ConfigCheck.only(StoreConfig.self, config)?.message == "expected a string, got array.")
    }

    @Test("a syntax error in each is left to the template checks")
    func syntaxErrorLeftToTemplates() {
        var config = Self.sampler
        config["each"] = "{{ get_humidity. }}"
        #expect(StoreConfig.issues(in: config).isEmpty)
    }

    @Test("the static output shape is unchanged; the each shape adds row_ids and count")
    func shapes() {
        #expect(ConfigCheck.keys(StoreConfig.declaredOutputShape) == ["table", "row_id", "inserted_at"])
        #expect(ConfigCheck.keys(StoreConfig.eachOutputShape)
            == ["table", "row_id", "inserted_at", "row_ids", "count"])
        #expect(StoreConfig.eachOutputShape["row_ids"] == ["number"])
        #expect(StoreConfig.eachElementRoot == "item")
        #expect(Slug.reserved.contains(StoreConfig.eachElementRoot), "no action can be called item")
        #expect(StoreConfig.eachLimit == 1000)
    }

    @Test("the sampler's {{ item.value | round: 1 }} gives null for a failed reading (filters pass null through)")
    func roundPassesNullThrough() throws {
        let failed: [String: JSONValue] = ["item": ["value": nil]]
        #expect(try Template.render("{{ item.value | round: 1 }}", context: failed) == .null)
        #expect(try Template.renderValue(["value": "{{ item.value | round: 1 }}"], context: failed) == ["value": nil])
        #expect(try Template.render("{{ item.value | round: 1 }}", context: ["item": ["value": 61.26]]) == 61.3)
    }
}
