@testable import FlowUI
import Testing

@Suite("Inspector field row layout")
struct InspectorFieldRowTests {
    @Test func templatesAlwaysStack() {
        #expect(InspectorFieldRow.Layout.for(kind: .template) == .stacked)
    }

    @Test func jsonStacksAndTextStaysInline() {
        #expect(InspectorFieldRow.Layout.for(kind: .json) == .stacked)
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
