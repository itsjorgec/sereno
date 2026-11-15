// DashboardToolbar — the open dashboard's toolbar (D-63 order note 2026-11-13, D-73, D-119, D-125), left to right:
// Refresh (⌘⌥R), the time range picker, then the primary "Add panel" (⌘⌥N). There is no layout mode (D-125): the
// grid's handles are always live. Tooltips read their shortcut from `MenuCommand`, so tooltip and key binding cannot
// drift.

import FlowEngine
import SwiftUI

struct DashboardToolbar: View {
    let model: DashboardModel

    /// The toolbar's controls in order; the body draws exactly these (D-125: no "Edit layout").
    enum Item: CaseIterable {
        case refresh, timeRange, addPanel
    }

    /// One height for all three controls: Refresh, the time range popup and Add panel are 28 pt
    /// (`Metrics.rowHeight`) with `Radius.control` corners, centred by the `HStack`.
    static let controlDensity = ControlDensity.regular

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            ForEach(Item.allCases, id: \.self) { item in
                control(item)
            }
        }
    }

    @ViewBuilder
    private func control(_ item: Item) -> some View {
        switch item {
        case .refresh:
            IconButton(
                systemImage: "arrow.clockwise", label: Self.tooltip("Refresh", .refreshDashboard),
                density: Self.controlDensity
            ) {
                model.refresh()
            }
            .disabled(model.document == nil)
        case .timeRange:
            TimeRangePicker(model: model)
        case .addPanel:
            PrimaryAddButton(noun: "panel", help: Self.tooltip("Add a panel", .addPanel)) {
                model.requestAddPanel()
            }
            .disabled(model.document == nil)
        }
    }

    /// "Refresh (⌘⌥R)": the text plus the menu command's shortcut, so tooltip and key binding cannot drift.
    static func tooltip(_ text: String, _ command: MenuCommand) -> String {
        command.shortcut.map { "\(text) (\($0.display))" } ?? text
    }
}

#Preview("Dashboard toolbar") {
    let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
    ControlPreviewPair {
        DashboardToolbar(model: model)
    }
    .task { await model.load() }
}
