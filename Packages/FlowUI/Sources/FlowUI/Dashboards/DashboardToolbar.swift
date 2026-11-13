// DashboardToolbar — the open dashboard's toolbar buttons (D-63, D-73, D-119): Edit layout (a toggle), Refresh,
// the time range picker, then the primary "Add panel" at the trailing end. The same three commands are in the View menu
// (`MenuCommand.addPanel`,
// `.toggleEditLayout`, `.refreshDashboard`), so the tooltips read their shortcuts from there.

import FlowEngine
import SwiftUI

struct DashboardToolbar: View {
    let model: DashboardModel

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            editLayoutButton
            IconButton(systemImage: "arrow.clockwise", label: Self.tooltip("Refresh", .refreshDashboard)) {
                model.refresh()
            }
            .disabled(model.document == nil)
            TimeRangePicker(model: model)
            PrimaryAddButton(noun: "panel", help: Self.tooltip("Add a panel", .addPanel)) {
                model.requestAddPanel()
            }
            .disabled(model.document == nil)
        }
    }

    @ViewBuilder
    private var editLayoutButton: some View {
        let editing = model.document?.isEditingLayout ?? false
        let tooltip = Self.tooltip(editing ? "Stop editing the layout" : "Move and resize panels", .toggleEditLayout)
        Group {
            if editing {
                Button("Edit layout") { model.toggleEditLayout() }
                    .buttonStyle(PrimaryButtonStyle())
            } else {
                Button("Edit layout") { model.toggleEditLayout() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
        .disabled(model.document == nil)
        .help(tooltip)
        .accessibilityValue(editing ? "On" : "Off")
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
