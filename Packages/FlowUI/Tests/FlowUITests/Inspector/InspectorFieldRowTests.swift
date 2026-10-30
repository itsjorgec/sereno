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
}
