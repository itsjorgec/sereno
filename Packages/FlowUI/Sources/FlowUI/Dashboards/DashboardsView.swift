// DashboardsView — the Dashboards section (D-63, ADR 0031 §5): the strip with the breadcrumb `Dashboards › Home ▾`
// (as the Data tab's, DESIGN §10; the popup is disabled in wave 1) and the toolbar, then the empty state or the
// grid (`DashboardGridHost`) of panel cards. The panel editor sheet (`PanelEditorSheet`, D-66) opens from
// `model.panelEditor`. Appearing activates the model (load, then start the panel runner); disappearing stops the
// runner, detaches the undo manager and saves pending edits.

import FlowEngine
import SwiftUI

/// The main-area slot for the Dashboards sidebar section; the model lives on `AppModel.dashboards` so it survives
/// switching sections.
struct DashboardsView: View {
    let app: AppModel
    @State private var model: DashboardModel?

    var body: some View {
        Group {
            if let model {
                DashboardSectionContent(model: model)
            } else {
                Color.clear
            }
        }
        .onAppear {
            if model == nil {
                model = app.dashboardModel()
            }
        }
    }
}

/// The section's content for one `DashboardModel`.
struct DashboardSectionContent: View {
    @Bindable var model: DashboardModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            DataToolbar {
                DashboardBreadcrumb(name: model.document?.dashboard.name ?? Dashboard.homeName)
                Spacer(minLength: DesignTokens.Spacing.sp2)
                DashboardToolbar(model: model)
            }
            if case let .failed(message) = model.document?.saveState {
                DataErrorBanner(message: "Could not save the dashboard: \(message)") {
                    Task { await model.document?.save() }
                }
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .sheet(item: $model.panelEditor) { request in
            if let document = model.document, let panel = model.editorPanel(for: request) {
                PanelEditorSheet(
                    panel: panel,
                    columns: document.columns,
                    autocomplete: model.autocomplete,
                    preview: model.panelQuery,
                    onSave: { model.savePanel($0, for: request) },
                    onCancel: { model.panelEditor = nil }
                )
                .task { await model.reloadSchema() }
            }
        }
        .task { await model.activate() }
        .onChange(of: model.document == nil, initial: true) { model.document?.attach(undoManager: undoManager) }
        .onDisappear {
            model.deactivate()
            model.document?.detachUndoManager()
            Task { await model.flush() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            SectionPlaceholder(symbol: "hourglass", title: "Opening…", message: "Loading your dashboard.")
        case let .failed(message):
            SectionPlaceholder(
                symbol: "exclamationmark.triangle", title: "Could not open the dashboard", message: message
            )
        case .loaded:
            if let document = model.document, !document.dashboard.panels.isEmpty {
                DashboardGridHost(model: model)
            } else {
                emptyState
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp3) {
            SectionPlaceholder(
                symbol: AppSection.dashboards.symbol,
                title: "No panels yet",
                message: "A panel runs a SQL query over your tables and shows the result as a number, table or chart."
            )
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 6)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Button("Add panel…") { model.requestAddPanel() }
                    .buttonStyle(PrimaryButtonStyle())
                if model.canAddHumidityPanels {
                    Button("Add humidity panels") { model.addHumidityPanels() }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("Average, by room and hourly humidity over the last 7 days")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
    }
}

/// `Dashboards › Home ▾` (D-63). Wave 1 has one dashboard, so the popup is disabled with a tooltip.
struct DashboardBreadcrumb: View {
    let name: String
    static let morePending = "More dashboards come in a later version"

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(AppSection.dashboards.label)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text("›")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Menu {
                Text(Self.morePending)
            } label: {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(name)
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Image(systemName: "chevron.down")
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(true)
            .accessibilityLabel("Dashboard: \(name)")
            .accessibilityHint(Self.morePending)
        }
        .help(Self.morePending)
    }
}

#Preview("Dashboards, empty") {
    let model = DashboardModel(
        store: InMemoryDashboardStore(),
        hasHumidityTable: { true },
        autosaveDelay: nil
    )
    ControlPreviewPair {
        DashboardSectionContent(model: model)
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
}

#Preview("Dashboards, humidity panels") {
    let model = DashboardModel(
        store: InMemoryDashboardStore(dashboards: [
            Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: Dashboard.humidityPanels()),
        ]),
        autosaveDelay: nil
    )
    ControlPreviewPair {
        DashboardSectionContent(model: model)
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
}

#Preview("Dashboards breadcrumb") {
    ControlPreviewPair {
        DashboardBreadcrumb(name: Dashboard.homeName)
    }
}
