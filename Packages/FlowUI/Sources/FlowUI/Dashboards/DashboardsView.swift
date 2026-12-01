// DashboardsView — the Dashboards section (D-72, ADR 0031 §5): `AppModel.dashboardRoute` picks the list page
// (`DashboardListView`) or one open dashboard. An open dashboard shows the strip with the breadcrumb
// `Dashboards › <name>` (the first crumb returns to the list) and the toolbar, then the empty state or the grid
// (`DashboardGridHost`) of panel cards. The panel editor sheet (`PanelEditorSheet`, D-66) opens from
// `model.panelEditor`. Appearing activates the model on the route's slug (open, then start the panel runner);
// disappearing stops the runner, detaches the undo manager and saves pending edits.

import FlowEngine
import SwiftUI

/// The main-area slot for the Dashboards sidebar section; both models live on `AppModel` so they survive switching
/// sections.
struct DashboardsView: View {
    let app: AppModel
    @State private var section: DashboardModel?
    @State private var list: DashboardListModel?

    var body: some View {
        Group {
            if let section, let list {
                switch app.dashboardRoute {
                case .list:
                    DashboardListView(model: list, onOpen: { app.openDashboard($0) })
                case let .open(slug):
                    DashboardSectionContent(
                        model: section, slug: slug, onShowList: { app.showDashboardList() },
                        onOpened: { app.revealOpenDashboardHome() }
                    )
                }
            } else {
                Color.clear
            }
        }
        .onAppear {
            if section == nil {
                section = app.dashboardModel()
                list = app.dashboardListModel()
            }
        }
    }
}

/// One open dashboard (`slug`) on a `DashboardModel`.
struct DashboardSectionContent: View {
    @Bindable var model: DashboardModel
    let slug: Slug
    var onShowList: () -> Void = {}
    /// After the dashboard loaded: one bound to another home switches the window to it (D-158).
    var onOpened: () -> Void = {}
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            DataToolbar {
                DashboardBreadcrumb(name: model.document?.dashboard.name ?? "", onShowList: onShowList)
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
                    preview: model.previewQuery,
                    onSave: { model.savePanel($0, for: request) },
                    onCancel: { model.panelEditor = nil }
                )
                .task { await model.reloadSchema() }
            }
        }
        .sheet(isPresented: $model.isEditingCustomRange) {
            CustomRangeSheet(model: model)
        }
        .blocksNavigation(while: model.isEditingCustomRange)
        .task(id: slug) {
            await model.activate(slug: slug)
            onOpened()
        }
        .onChange(of: model.document.map(ObjectIdentifier.init), initial: true) {
            model.document?.attach(undoManager: undoManager)
        }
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
                PrimaryAddButton(noun: "panel", help: DashboardToolbar.tooltip("Add a panel", .addPanel)) {
                    model.requestAddPanel()
                }
                if model.canAddHumidityPanels {
                    Button("Add humidity panels") { model.addHumidityPanels() }
                        .buttonStyle(SecondaryButtonStyle())
                        .help("Average humidity, by room and over time, for the dashboard's time range")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
    }
}

/// `Dashboards › <name>` (D-72): the first crumb is a button back to the list; the name is the open dashboard's.
struct DashboardBreadcrumb: View {
    let name: String
    var onShowList: () -> Void = {}

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Button(action: onShowList) {
                Text(AppSection.dashboards.label)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Show all dashboards")
            .accessibilityLabel("All dashboards")
            Text("›")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(name)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .accessibilityLabel("Dashboard: \(name)")
        }
    }
}

#Preview("Dashboards, empty") {
    let model = DashboardModel(
        store: InMemoryDashboardStore(),
        hasHumidityTable: { true },
        autosaveDelay: nil
    )
    ControlPreviewPair {
        DashboardSectionContent(model: model, slug: Dashboard.homeSlug)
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
        DashboardSectionContent(model: model, slug: Dashboard.homeSlug)
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
}

#Preview("Dashboards breadcrumb") {
    ControlPreviewPair {
        DashboardBreadcrumb(name: Dashboard.homeName)
    }
}
