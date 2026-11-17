// DeviceEventHeldForTests — the Device Event trigger's `held_for` field (ADR 0025 §3, notes 2026-11-16).

import FlowEngine
import Testing

@Suite("DeviceEventConfig held_for (ADR 0025 §3, notes 2026-11-16)")
struct DeviceEventHeldForTests {
    private static func config(
        condition: String = "equals",
        value: JSONValue? = false,
        heldFor: JSONValue?,
        debounceMs: Int? = nil
    ) -> [String: JSONValue] {
        var config: [String: JSONValue] = ["device_id": "homekit:A:B", "capability": "on_off", "condition": .string(
            condition
        )]
        if let value {
            config["value"] = value
        }
        if let heldFor {
            config["held_for"] = heldFor
        }
        if let debounceMs {
            config["debounce_ms"] = .number(Double(debounceMs))
        }
        return config
    }

    @Test("absent or null held_for keeps today's behaviour")
    func absentIsNil() throws {
        let absent = try #require(DeviceEventConfig(config: Self.config(heldFor: nil)))
        #expect(absent.heldFor == nil)
        let null = try #require(DeviceEventConfig(config: Self.config(heldFor: .null)))
        #expect(null.heldFor == nil)
    }

    @Test(
        "held_for reads Delay's duration spelling",
        arguments: [
            (JSONValue.string("10m"), 600.0), (.string("30s"), 30), (.string("1h30m"), 5400), (.number(90), 90),
            (.string("2"), 2),
        ]
    )
    func spellings(raw: JSONValue, seconds: Double) throws {
        let decoded = try #require(DeviceEventConfig(config: Self.config(heldFor: raw)))
        #expect(decoded.heldFor?.seconds == seconds)
    }

    @Test("every state condition accepts held_for")
    func stateConditions() {
        #expect(ConfigCheck.isClean(DeviceEventConfig.self, Self.config(heldFor: "5m")))
        for condition in ["greater_than", "less_than"] {
            #expect(ConfigCheck.isClean(
                DeviceEventConfig.self, Self.config(condition: condition, value: 25, heldFor: "5m")
            ))
        }
        #expect(ConfigCheck.isClean(
            DeviceEventConfig.self, Self.config(condition: "between", value: [20, 30], heldFor: "5m")
        ))
        #expect(DeviceEventConfig.holdableConditions == [.equals, .greaterThan, .lessThan, .between])
    }

    @Test("changed and the crossings reject held_for", arguments: ["changed", "crosses_above", "crosses_below"])
    func changeConditionsReject(condition: String) {
        let value: JSONValue? = condition == "changed" ? nil : 25
        let issue = ConfigCheck.only(DeviceEventConfig.self, Self.config(
            condition: condition, value: value, heldFor: "5m"
        ))
        #expect(issue?.field == "held_for")
        #expect(issue?.message
            == "held_for needs a condition that describes a state: equals, greater_than, less_than or between.")
    }

    @Test("held_for with a debounce is rejected; a zero debounce is fine")
    func debounceRejects() {
        let issue = ConfigCheck.only(DeviceEventConfig.self, Self.config(heldFor: "5m", debounceMs: 500))
        #expect(issue == ConfigIssue(field: "held_for", message: "held_for and debounce_ms cannot be combined."))
        #expect(ConfigCheck.isClean(DeviceEventConfig.self, Self.config(heldFor: "5m", debounceMs: 0)))
    }

    @Test("malformed, zero, sub-second and templated held_for are rejected on the field")
    func malformed() {
        for raw: JSONValue in ["soon", 0, -5, 0.5, "{{ x }}", true, ""] {
            #expect(
                ConfigCheck.fields(DeviceEventConfig.self, Self.config(heldFor: raw)) == ["held_for"],
                Comment(rawValue: "\(raw)")
            )
        }
        #expect(ConfigCheck.only(DeviceEventConfig.self, Self.config(heldFor: 0.5))?.message
            == "must be at least 1 second.")
    }

    @Test("the declared shape gains held_since and held_for_seconds only with held_for")
    func shape() {
        let plain = DeviceEventConfig.declaredOutputShape(for: Self.config(heldFor: nil))
        #expect(plain == DeviceEventConfig.declaredOutputShape)
        let held = DeviceEventConfig.declaredOutputShape(for: Self.config(heldFor: "10m"))
        #expect(ConfigCheck.keys(held) == ConfigCheck.keys(DeviceEventConfig.declaredOutputShape)
            .union(["held_since", "held_for_seconds"]))
        #expect(held["held_since"] == "string")
        #expect(held["held_for_seconds"] == "number")
        #expect(DeviceEventConfig.declaredOutputShape(for: Self.config(heldFor: .null)) == plain)
    }
}
