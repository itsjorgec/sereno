// CapabilityChoiceTests — picking another capability on a Device Event trigger (D-92 hand-off): a stored condition
// that no longer fits resets to "It changes" and clears its value; one that still fits is kept. A Device Action
// only stores the capability.

import FlowEngine
@testable import FlowUI
import Testing

struct CapabilityChoiceTests {
    private let removal = InspectorFieldCoding.removal

    @Test("A threshold on a number capability survives a change to another number capability")
    func keepsWhatFits() {
        let config: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        let edits = CapabilityChoice.edits(choosing: "temperature", in: config, type: .deviceEvent)
        #expect(edits == ["capability": .string("temperature")])
    }

    @Test("A condition that does not fit the new capability resets to \"changes\" and clears its value")
    func resetsWhatDoesNotFit() {
        let config: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        let edits = CapabilityChoice.edits(choosing: "motion", in: config, type: .deviceEvent)
        #expect(edits["capability"] == .some(.string("motion")))
        #expect(edits["condition"] == .some(.string("changed")))
        #expect(edits["value"] == .some(removal))
    }

    @Test("A folded state that the new capability also has is kept with its value")
    func keepsFoldedState() {
        let config: [String: JSONValue] = ["capability": "contact", "condition": "equals", "value": "open"]
        let edits = CapabilityChoice.edits(choosing: "target_position", in: config, type: .deviceEvent)
        #expect(edits == ["capability": .string("target_position")])
    }

    @Test("A folded state the new capability lacks resets")
    func resetsFoldedState() {
        let config: [String: JSONValue] = ["capability": "lock", "condition": "equals", "value": "secured"]
        let edits = CapabilityChoice.edits(choosing: "contact", in: config, type: .deviceEvent)
        #expect(edits["condition"] == .some(.string("changed")))
        #expect(edits["value"] == .some(removal))
    }

    @Test("\"It changes\" is kept; the same capability again and a Device Action store only the capability")
    func onlyTheCapability() {
        let changes: [String: JSONValue] = ["capability": "humidity", "condition": "changed"]
        #expect(CapabilityChoice.edits(choosing: "motion", in: changes, type: .deviceEvent)
            == ["capability": .string("motion")])
        let same: [String: JSONValue] = ["capability": "humidity", "condition": "greater_than", "value": 60]
        #expect(CapabilityChoice.edits(choosing: "humidity", in: same, type: .deviceEvent)
            == ["capability": .string("humidity")])
        let action: [String: JSONValue] = ["capability": "on_off", "value": true]
        #expect(CapabilityChoice.edits(choosing: "brightness", in: action, type: .deviceAction)
            == ["capability": .string("brightness")])
        #expect(CapabilityChoice.edits(choosing: "", in: action, type: .deviceAction) == ["capability": removal])
    }
}
