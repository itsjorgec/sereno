@testable import FlowUI
import SwiftUI
import Testing

@Suite("Inspector footer height")
struct InspectorFooterTests {
    @Test func keyIsRenamed() {
        #expect(InspectorFooter.heightKey == "ui.inspector.footerHeight")
    }

    @Test func defaultFitsTheRange() {
        let range = InspectorFooter.range(maxHeight: 1000)
        #expect(range.contains(InspectorMetrics.footerDefault))
        #expect(InspectorFooter.clampedHeight(stored: Double(InspectorMetrics.footerDefault), maxHeight: 1000)
            == InspectorMetrics.footerDefault)
    }

    @Test func clampsBothEnds() {
        #expect(InspectorFooter.clampedHeight(stored: 10, maxHeight: 600) == InspectorMetrics.footerMin)
        #expect(InspectorFooter.clampedHeight(stored: 5000, maxHeight: 600) == 600)
    }

    @Test func tinyInspectorKeepsTheMinimum() {
        #expect(InspectorFooter.clampedHeight(stored: 400, maxHeight: 100) == InspectorMetrics.footerMin)
    }
}

@Suite("Inspector footer common fields")
@MainActor
struct InspectorFooterLayoutTests {
    @Test("on_error (a popup) and timeout (a duration) take D-48's inline layout, like the form's plain controls")
    func commonFieldsAreInline() {
        #expect(InspectorFieldRow.Layout.for(kind: .select([]), multiline: false) == .inline)
        #expect(InspectorFieldRow.Layout.for(kind: .duration, multiline: false) == .inline)
    }

    @Test("the footer's label column is the form's shared width, leading-aligned at the content edge")
    func labelColumnIsSharedAndLeading() {
        #expect(CommonFieldRow<EmptyView>.labelWidth == LabeledRow<EmptyView>.labelWidth)
        #expect(CommonFieldRow<EmptyView>.labelAlignment == LabeledRow<EmptyView>.labelAlignment)
        #expect(InspectorMetrics.controlInset == CommonFieldRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2)
    }
}
