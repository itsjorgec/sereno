// DashboardToolbar — the Dashboards toolbar buttons (D-63): Add panel…, Edit layout (a toggle), Refresh. The same
// three commands are in the View menu (`MenuCommand.addPanel`, `.toggleEditLayout`, `.refreshDashboard`), so the
// tooltips read their shortcuts from there. Also the placeholder "Add panel" sheet the panel editor (task 8.8,
// D-66) replaces.

import FlowEngine
import SwiftUI

struct DashboardToolbar: View {
    let model: DashboardModel

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Button("Add panel…") { model.requestAddPanel() }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(model.document == nil)
                .help(Self.tooltip("Add a panel", .addPanel))
            editLayoutButton
            IconButton(systemImage: "arrow.clockwise", label: Self.tooltip("Refresh", .refreshDashboard)) {
                model.refresh()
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

/// The "Add panel…" sheet until the panel editor (task 8.8, D-66) replaces it: a title, then Add creates the panel
/// at the first free 6×4 spot as a stat panel with no SQL.
struct AddPanelSheetPlaceholder: View {
    let document: DashboardDocument
    var onDone: () -> Void
    @State private var title = DashboardDocument.untitledPanel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Add panel")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            TextField("Title", text: $title, prompt: Text("Average humidity"))
                .textFieldStyle(.roundedBorder)
                .font(DesignTokens.Typography.body)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer()
                SecondaryButton("Cancel", action: onDone)
                    .keyboardShortcut(.cancelAction)
                Button("Add") {
                    var panel = document.makeNewPanel()
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    panel.title = trimmed.isEmpty ? DashboardDocument.untitledPanel : trimmed
                    document.addPanel(panel)
                    onDone()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
    }
}

#Preview("Dashboard toolbar") {
    let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
    ControlPreviewPair {
        DashboardToolbar(model: model)
    }
    .task { await model.load() }
}

#Preview("Add panel sheet") {
    ControlPreviewPair {
        AddPanelSheetPlaceholder(document: DashboardDocument(dashboard: .makeHome(), save: nil)) {}
    }
}
