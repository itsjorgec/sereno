@testable import FlowUI
import Testing

@Suite("Inspector field row layout")
struct InspectorFieldRowTests {
    @Test func templatesAlwaysStack() {
        #expect(InspectorFieldRow.Layout.for(kind: .template, multiline: false) == .stacked)
        #expect(InspectorFieldRow.Layout.for(kind: .template, multiline: true) == .stacked)
    }

    @Test func jsonStacksAndTextStaysInline() {
        #expect(InspectorFieldRow.Layout.for(kind: .json, multiline: false) == .stacked)
        #expect(InspectorFieldRow.Layout.for(kind: .text, multiline: false) == .inline)
        #expect(InspectorFieldRow.Layout.for(kind: .boolean, multiline: false) == .inline)
    }

    @Test("Set to always has its own line (D-48, D-91)")
    func setToStacks() throws {
        #expect(InspectorFieldRow.Layout.for(kind: .capabilityValue, multiline: false) == .stacked)
        let value = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "value" })
        #expect(value.label == "Set to")
        #expect(InspectorFieldRow.Layout.for(kind: value.kind, multiline: value.isMultiline) == .stacked)
        #expect(value.isStacked)
    }
}
