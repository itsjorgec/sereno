@testable import FlowUI
import Testing

@Suite("Inspector field row layout")
struct InspectorFieldRowTests {
    @Test func templatesAlwaysStack() {
        #expect(InspectorFieldRow.Layout.for(kind: .template) == .stacked)
    }

    @Test("a key/value section draws its own label line (D-137); text stays inline")
    func jsonIsASectionAndTextStaysInline() {
        #expect(InspectorFieldRow.Layout.for(kind: .json) == .section)
        #expect(InspectorFieldRow.Layout.for(kind: .text) == .inline)
        #expect(InspectorFieldRow.Layout.for(kind: .boolean) == .inline)
    }

    @Test("Set to always has its own line (D-48, D-91)")
    func setToStacks() throws {
        #expect(InspectorFieldRow.Layout.for(kind: .capabilityValue) == .stacked)
        let value = try #require(ActionSchemas.fields(for: .deviceAction).first { $0.key == "value" })
        #expect(value.label == "Set to")
        #expect(InspectorFieldRow.Layout.for(kind: value.kind) == .stacked)
    }
}
