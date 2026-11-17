// HeldForFieldTests — the Device Event trigger's "Held for" row (D-136; ADR 0025 §3, notes 2026-11-16).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Inspector: Held for (D-136)")
struct HeldForFieldTests {
    private static func rows(_ config: [String: JSONValue]) -> [FieldSchema] {
        ActionSchemas.visibleFields(for: .deviceEvent, config: config)
    }

    private static func heldFor(_ config: [String: JSONValue]) throws -> FieldSchema {
        try #require(rows(config).first { $0.key == "held_for" })
    }

    private static let humidity: [String: JSONValue] = ["device_id": "any", "capability": "humidity"]

    @Test("the row is a duration field right after Debounce, with its help and an example")
    func placement() throws {
        let config = Self.humidity.merging(["condition": "greater_than", "value": 70]) { $1 }
        let keys = Self.rows(config).map(\.key)
        let debounce = try #require(keys.firstIndex(of: "debounce_ms"))
        #expect(keys[debounce + 1] == "held_for")
        let row = try Self.heldFor(config)
        #expect(row.label == "Held for")
        #expect(row.kind == .duration)
        #expect(row.help == "Fires once the condition has held this long. Leave empty to fire at once.")
        #expect(row.placeholder == "10m")
        #expect(!row.isDisabled)
        #expect(ActionSchemas.fields(for: .deviceEvent).contains { $0.key == "held_for" })
    }

    @Test("every state condition leaves the row enabled", arguments: ["equals", "greater_than", "less_than", "between"])
    func enabledForStates(condition: String) throws {
        let value: JSONValue = condition == "between" ? [40, 60] : 50
        let config = Self.humidity.merging(["condition": .string(condition), "value": value]) { $1 }
        #expect(try !Self.heldFor(config).isDisabled)
    }

    @Test("Changed and the crossings disable the row and say why", arguments: [
        nil, "changed", "crosses_above", "crosses_below",
    ] as [String?])
    func disabledForChanges(condition: String?) throws {
        var config = Self.humidity
        if let condition {
            config["condition"] = .string(condition)
            config["value"] = condition == "changed" ? nil : 60
        }
        let row = try Self.heldFor(config)
        #expect(row.isDisabled)
        #expect(row.help == ActionSchemas.heldForDisabledHelp)
    }

    @Test("a value stored under a change condition stays editable so it can be cleared")
    func storedStaysEditable() throws {
        let config = Self.humidity.merging(["condition": "crosses_above", "value": 60, "held_for": "5m"]) { $1 }
        #expect(try !Self.heldFor(config).isDisabled)
        #expect(DeviceEventConfig.issues(in: config).map(\.field) == ["held_for"])
    }

    @Test("a button disables the row: a press has no state to hold")
    func buttonDisables() throws {
        let config: [String: JSONValue] = [
            "device_id": "any", "capability": "button", "condition": "equals", "value": "single",
        ]
        let row = try Self.heldFor(config)
        #expect(row.isDisabled)
        #expect(row.help == "Does not apply to a button: a press has no state to hold.")
    }
}
