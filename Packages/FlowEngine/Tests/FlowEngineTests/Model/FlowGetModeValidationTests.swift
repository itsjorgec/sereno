// FlowGetModeValidationTests — the validation and shape side of Device Action `get` and Store `each`
// (ADR 0033 §3, §4), and the Device Event threshold that refers to other values.

import FlowEngine
import Testing

@Suite("Get mode, Store each and trigger threshold validation")
struct FlowGetModeValidationTests {
    /// Schedule → Device Action get (any) → Store, with `store` configured by the caller.
    private func sampler(store: [String: JSONValue]) -> Flow {
        Flow(
            slug: "sampler",
            name: "Sampler",
            actions: [
                Action(
                    slug: "every", type: .schedule, name: "Every", config: ["mode": "interval", "expression": "30m"]
                ),
                Action(
                    slug: "get_humidity", type: .deviceAction, name: "Get",
                    config: ["mode": "get", "device_id": "any", "capability": "humidity"]
                ),
                Action(slug: "store", type: .store, name: "Store", config: store),
            ],
            edges: [Edge(from: "every", to: "get_humidity"), Edge(from: "get_humidity", to: "store")]
        )
    }

    private static let row: JSONValue = [
        "device_id": "{{ item.device.id }}",
        "value": "{{ item.value | round: 1 }}",
        "room": "{{ get_humidity.capability }}",
    ]

    /// A Device Event trigger feeding a Transform, with `config` on the trigger.
    private func triggered(_ config: [String: JSONValue]) -> Flow {
        Flow(
            slug: "watch",
            name: "Watch",
            actions: [
                Action(slug: "start", type: .deviceEvent, name: "Start", config: config),
                Action(slug: "echo", type: .transform, name: "Echo", config: ["template": ["ok": true]]),
            ],
            edges: [Edge(from: "start", to: "echo")]
        )
    }

    private func threshold(_ condition: String, _ value: JSONValue) -> [String: JSONValue] {
        ["device_id": "any", "capability": "humidity", "condition": .string(condition), "value": value]
    }

    // MARK: - Store shape

    @Test("Store's shape follows each: the each shape with it, the static one without or when blank")
    func storeShape() {
        let with: [String: JSONValue] = ["table": "humidity", "row": Self.row, "each": "{{ get_humidity.readings }}"]
        #expect(StoreConfig.declaredOutputShape(for: with) == StoreConfig.eachOutputShape)
        #expect(StoreConfig.declaredOutputShape(for: ["table": "t", "row": [:]]) == StoreConfig.declaredOutputShape)
        #expect(StoreConfig.declaredOutputShape(for: ["each": "  "]) == StoreConfig.declaredOutputShape)
        #expect(StoreConfig.declaredOutputShape(for: ["each": .null]) == StoreConfig.declaredOutputShape)
        // Lenient while editing: no table yet, and the shape is already the each one.
        #expect(StoreConfig.declaredOutputShape(for: ["each": "{{ x }}"]) == StoreConfig.eachOutputShape)

        let action = Action(slug: "store", type: .store, name: "Store", config: with)
        #expect(ActionConfigs.declaredOutputShape(for: action) == StoreConfig.eachOutputShape)
        #expect(ActionConfigs.declaredOutputShape(for: action)["row_ids"] == ["number"])
        var plain = action
        plain.config["each"] = nil
        #expect(ActionConfigs.declaredOutputShape(for: plain) == StoreConfig.declaredOutputShape)
    }

    // MARK: - item in a Store row

    @Test("with each, item under row is a root: no issue")
    func itemResolvesUnderRow() {
        let flow = sampler(store: ["table": "humidity", "each": "{{ get_humidity.readings }}", "row": Self.row])
        #expect(flow.validate().isEmpty)
    }

    @Test("with each, item in a whole-value row template resolves too")
    func itemInWholeRow() {
        let flow = sampler(store: ["table": "humidity", "each": "{{ get_humidity.readings }}", "row": "{{ item }}"])
        #expect(flow.validate().isEmpty)
    }

    @Test("without each (absent or blank), item in a row is unresolved")
    func itemWithoutEach() {
        for each: JSONValue? in [nil, "", "   "] {
            var store: [String: JSONValue] = ["table": "humidity", "row": Self.row]
            store["each"] = each
            let issues = sampler(store: store).validate()
            #expect(issues.map(\.code) == [.unresolvedReference, .unresolvedReference], "\(issues)")
            #expect(issues.map(\.field) == ["row.device_id", "row.value"])
        }
    }

    @Test("item in each itself stays unresolved")
    func itemInEach() throws {
        let flow = sampler(store: ["table": "humidity", "each": "{{ item.readings }}", "row": Self.row])
        let issues = flow.validate()
        #expect(issues.count == 1)
        let issue = try #require(issues.first)
        #expect(issue.code == .unresolvedReference)
        #expect(issue.field == "each")
    }

    @Test("item stays unresolved in the other Store fields and in other actions")
    func itemElsewhere() throws {
        let store: [String: JSONValue] = [
            "table": "humidity", "each": "{{ get_humidity.readings }}", "row": Self.row,
            "mode": "upsert", "key_fields": ["{{ item.x }}"],
        ]
        var flow = sampler(store: store)
        flow.actions[1].config["timeout_seconds"] = "{{ item.limit }}"
        let fields = flow.validate().filter { $0.code == .unresolvedReference }
            .map { "\($0.action?.rawValue ?? ""):\($0.field ?? "")" }
        #expect(fields == ["get_humidity:timeout_seconds", "store:key_fields[0]"])
    }

    @Test("a field named like row but not under it does not get item")
    func rowPrefixOnly() throws {
        let flow = sampler(store: [
            "table": "humidity", "each": "{{ get_humidity.readings }}", "row": Self.row,
            "rows_note": "{{ item.x }}",
        ])
        let issue = try #require(flow.validate().first { $0.code == .unresolvedReference })
        #expect(issue.field == "rows_note")
    }

    // MARK: - Trigger threshold

    @Test("a threshold template with a reference is a trigger_value_reference warning", arguments: [
        "{{ env.limit }}", "{{ trigger.value }}", "{{ echo.ok }} ", "{{ ghost }}",
    ])
    func thresholdReference(template: String) throws {
        let issues = triggered(threshold("greater_than", .string(template))).validate()
            .filter { $0.code == .triggerValueReference }
        #expect(issues.count == 1)
        let issue = try #require(issues.first)
        #expect(issue.severity == .warning)
        #expect(issue.action == "start")
        #expect(issue.field == "value")
        #expect(issue.message == "Action \"start\", field value: A trigger's threshold is worked out before any event "
            + "exists, so it cannot refer to other values. Use a number, or a template without references.")
        #expect(FlowIssue.Code.triggerValueReference.rawValue == "trigger_value_reference")
    }

    @Test("every condition that uses value is checked, between and equals included")
    func thresholdConditions() {
        for condition in ["equals", "less_than", "between", "crosses_above", "crosses_below"] {
            let flow = triggered(threshold(condition, "{{ env.limit }}"))
            #expect(flow.validate().count { $0.code == .triggerValueReference } == 1, "\(condition)")
        }
        // equals takes any JSON, so a reference nested in an object or array is found too.
        let nested = triggered(threshold("equals", ["level": "{{ env.level }}"]))
        #expect(nested.validate().count { $0.code == .triggerValueReference } == 1)
    }

    @Test("plain numbers, reference-free templates, changed and a syntax error raise no such warning")
    func thresholdClean() {
        let cases: [[String: JSONValue]] = [
            threshold("greater_than", 50),
            threshold("greater_than", "{{ 50 + 10 }}"),
            threshold("between", [40, 60]),
            threshold("between", "{{ 40 }}"),
            threshold("equals", "{{ \"on\" | upper }}"),
            threshold("equals", "on"),
            threshold("changed", "{{ env.limit }}"),
            ["device_id": "any", "capability": "humidity", "value": "{{ env.limit }}"],
            threshold("greater_than", "{{ env.limit"),
        ]
        for config in cases {
            #expect(triggered(config).validate().allSatisfy { $0.code != .triggerValueReference }, "\(config)")
        }
    }

    @Test("the threshold warning sits after template issues and before config issues")
    func thresholdOrdering() throws {
        var flow = triggered(threshold("greater_than", "{{ ghost }}"))
        flow.actions[1].config["template"] = nil
        let codes = flow.validate().map(\.code)
        let warning = try #require(codes.firstIndex(of: .triggerValueReference))
        #expect(try warning > #require(codes.firstIndex(of: .unresolvedReference)))
        #expect(try warning < #require(codes.firstIndex(of: .invalidConfig)))
    }
}
