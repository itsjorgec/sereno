@testable import FlowUI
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
