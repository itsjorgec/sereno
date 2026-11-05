@testable import FlowUI
import Testing

@Suite("Panel editor sheet size (D-66)")
struct PanelEditorSheetSizeTests {
    private let margin = 2 * DesignTokens.Spacing.sp6

    @Test("A large window gets the preferred height")
    func largeWindow() {
        #expect(PanelEditorSheet.height(for: 2000) == DesignTokens.Metrics.dashboardEditorHeight)
        let exact = DesignTokens.Metrics.dashboardEditorHeight + margin
        #expect(PanelEditorSheet.height(for: exact) == DesignTokens.Metrics.dashboardEditorHeight)
    }

    @Test("A window shorter than the sheet plus margins shrinks it, keeping sp6 above and below")
    func smallWindow() {
        let minimum = DesignTokens.Metrics.minimumWindow.height
        #expect(minimum < DesignTokens.Metrics.dashboardEditorHeight + margin)
        #expect(abs(PanelEditorSheet.height(for: minimum) - (minimum - margin)) < 0.001)
        #expect(PanelEditorSheet.height(for: 0) == 0)
    }
}
