// DataFooterHeightTests — the Data table's paging footer: the "Rows per page" popup takes the 28 pt height of the
// Prev / Next buttons beside it (owner screenshot, 2026-11-15), the same rule as the dashboard toolbar.

@testable import FlowUI
import SwiftUI
import Testing

#if canImport(AppKit)
    import AppKit
#endif

@Suite("Data footer heights")
@MainActor
struct DataFooterHeightTests {
    @Test("The footer popup density is the 28 pt button height")
    func tokens() {
        #expect(DataTableView.footerControlDensity == .regular)
        #expect(PopupButtonMetrics.height(DataTableView.footerControlDensity) == DesignTokens.Metrics.rowHeight)
    }

    #if canImport(AppKit)
        private func height(_ view: some View) -> CGFloat {
            let host = NSHostingView(rootView: view.fixedSize())
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        @Test("The rows-per-page popup lays out at the same height as Prev and Next")
        func measured() {
            let popup = height(PopupButton(
                selection: .constant(100), items: [PopupItem(100, title: "100 rows")],
                accessibilityLabel: "Rows per page", density: DataTableView.footerControlDensity
            ))
            let prev = height(SecondaryButton("Prev") {})
            #expect(prev == DesignTokens.Metrics.rowHeight)
            #expect(popup == prev)
        }
    #endif
}
