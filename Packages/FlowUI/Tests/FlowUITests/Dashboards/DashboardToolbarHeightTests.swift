// DashboardToolbarHeightTests — the dashboard toolbar's three controls share one height (owner screenshot,
// 2026-11-15): Refresh, the time range popup and Add panel are all `ControlDensity.regular` (`Metrics.rowHeight`,
// 28 pt), while a popup with no density keeps the 24 pt form-field height. The token check runs everywhere; the
// measured check lays each control out offscreen in an `NSHostingView` (no probe, so it needs no serialized suite).

import FlowEngine
@testable import FlowUI
import SwiftUI
import Testing

#if canImport(AppKit)
    import AppKit
#endif

@Suite("Dashboard toolbar heights")
@MainActor
struct DashboardToolbarHeightTests {
    @Test("The toolbar density is the 28 pt button height; a popup without one keeps the 24 pt field height")
    func tokens() {
        #expect(DashboardToolbar.controlDensity == .regular)
        #expect(PopupButtonMetrics.height(DashboardToolbar.controlDensity) == DesignTokens.Metrics.rowHeight)
        #expect(ControlDensity.regular.height == DesignTokens.Metrics.rowHeight)
        #expect(PopupButtonMetrics.height(nil) == DesignTokens.Metrics.popupFieldHeight)
        #expect(PopupButtonMetrics.height(.dense) == DesignTokens.Metrics.denseControlHeight)
    }

    #if canImport(AppKit)
        private func height(_ view: some View) -> CGFloat {
            let host = NSHostingView(rootView: view.fixedSize())
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }

        @Test("Refresh, the time range popup and Add panel lay out at the same height")
        func measured() {
            let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
            let refresh = height(IconButton(
                systemImage: "arrow.clockwise", label: "Refresh", density: DashboardToolbar.controlDensity
            ) {})
            let range = height(TimeRangePicker(model: model))
            let add = height(PrimaryAddButton(noun: "panel") {})
            #expect(refresh == DesignTokens.Metrics.rowHeight)
            #expect(range == DesignTokens.Metrics.rowHeight)
            #expect(add == DesignTokens.Metrics.rowHeight)
            let field = height(PopupButton(
                selection: .constant(1), items: [PopupItem(1, title: "One")], accessibilityLabel: "One"
            ))
            #expect(field == DesignTokens.Metrics.popupFieldHeight, "other popups keep their height")
        }
    #endif
}
