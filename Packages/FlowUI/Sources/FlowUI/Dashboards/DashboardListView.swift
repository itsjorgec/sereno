// DashboardListView — the Dashboards list page (D-72; the Data overview pattern, DESIGN §10): the toolbar with the
// title, the count and the primary "Add dashboard" (D-73), then a table Name · Panels · Last updated · Description
// with a pinned, sortable header and hover rows. A row click opens the dashboard; the row menu offers Open,
// Rename…, Duplicate and Delete…. The empty state offers "Add dashboard" too.

import FlowEngine
import FlowServices
import SwiftUI

struct DashboardListView: View {
    @Bindable var model: DashboardListModel
    var onOpen: (Slug) -> Void
    @State private var hovered: Slug?

    private typealias Column = DashboardListModel.Column

    /// Column widths in row heights (the Data overview's proportions); Description takes the rest.
    private static let widths: [Column: CGFloat] = [
        .name: DesignTokens.Metrics.rowHeight * 8,
        .panels: DesignTokens.Metrics.rowHeight * 3,
        .updated: DesignTokens.Metrics.rowHeight * 5,
    ]

    var body: some View {
        VStack(spacing: 0) {
            SectionListHeader(
                title: AppSection.dashboards.label, search: $model.search, searchPlaceholder: "Search dashboards",
                count: model.phase == .loaded ? countLabel : nil, addNoun: "dashboard",
                addHelp: DashboardToolbar.tooltip("Add a dashboard", .addDashboard),
                addEnabled: model.phase == .loaded, onAdd: { model.sheet = .add }
            )
            if let message = model.errorMessage {
                DataErrorBanner(message: message) { model.errorMessage = nil }
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DesignTokens.Colors.surface)
        .task { await model.load() }
        .sheet(item: $model.sheet) { sheet in
            DashboardListSheetView(model: model, sheet: sheet, onOpen: onOpen)
        }
    }

    private var addButton: some View {
        PrimaryAddButton(noun: "dashboard", help: DashboardToolbar.tooltip("Add a dashboard", .addDashboard)) {
            model.sheet = .add
        }
        .disabled(model.phase != .loaded)
    }

    private var countLabel: String {
        SectionCount.text(
            shown: model.sortedSummaries.count, total: model.summaries.count, singular: "dashboard",
            plural: "dashboards", filtered: SectionCount.isSearching(model.search)
        )
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle, .loading:
            SectionPlaceholder(symbol: "hourglass", title: "Opening…", message: "Loading your dashboards.")
        case let .failed(message):
            SectionPlaceholder(
                symbol: "exclamationmark.triangle", title: "Could not list the dashboards", message: message
            )
        case .loaded:
            if model.summaries.isEmpty {
                emptyState
            } else if model.sortedSummaries.isEmpty {
                SectionPlaceholder(
                    symbol: "magnifyingglass", title: "No dashboards match “\(model.search)”",
                    message: "Try a different search."
                )
            } else {
                table
            }
        }
    }

    // MARK: Table

    private var table: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(model.sortedSummaries) { summary in
                        row(summary)
                    }
                } header: {
                    header
                }
            }
            .frame(minWidth: 0, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(Column.allCases, id: \.self) { column in
                Button {
                    model.toggleSort(column)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Text(column.title).lineLimit(1)
                        if model.sort.column == column {
                            Image(systemName: model.sort.ascending ? "arrow.up" : "arrow.down")
                                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
                                .foregroundStyle(DesignTokens.Colors.accent)
                        }
                    }
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                    .foregroundStyle(model.sort.column == column
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                    .padding(.horizontal, DesignTokens.Spacing.sp3)
                    .frame(width: Self.widths[column], height: DataMetrics.headerHeight, alignment: alignment(column))
                    .frame(maxWidth: Self.widths[column] == nil ? .infinity : nil, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sort by \(column.title)")
            }
        }
        .background(DesignTokens.Colors.surface)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
    }

    private func alignment(_ column: Column) -> Alignment {
        column == .panels ? .trailing : .leading
    }

    private func row(_ summary: DashboardSummary) -> some View {
        HStack(spacing: 0) {
            cell(.name) {
                Text(summary.name)
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            cell(.panels) { secondary(DataFormat.count(summary.panelCount)).monospacedDigit() }
            cell(.updated) { secondary(DataFormat.relative(summary.updatedAt, now: Date())) }
            cell(.description) { secondary(summary.description ?? "—") }
        }
        .padding(.vertical, DataDensity.comfortable.verticalPadding)
        .background(hovered == summary.slug ? DesignTokens.Colors.surfaceHover : Color.clear)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? summary.slug : (hovered == summary.slug ? nil : hovered) }
        .onTapGesture { onOpen(summary.slug) }
        .contextMenu { menu(summary) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen(summary.slug) }
    }

    private func cell(_ column: Column, @ViewBuilder content: () -> some View) -> some View {
        content()
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(width: Self.widths[column], alignment: alignment(column))
            .frame(maxWidth: Self.widths[column] == nil ? .infinity : nil, alignment: .leading)
    }

    private func secondary(_ text: String) -> Text {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    @ViewBuilder
    private func menu(_ summary: DashboardSummary) -> some View {
        Button("Open") { onOpen(summary.slug) }
        Button("Rename…") { model.sheet = .rename(summary) }
        Button("Duplicate") {
            Task {
                do {
                    try await model.duplicate(summary.slug)
                } catch {
                    model.errorMessage = "Could not duplicate “\(summary.name)”: \(error)"
                }
            }
        }
        Divider()
        Button("Delete…", role: .destructive) { model.sheet = .delete(summary) }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp3) {
            SectionPlaceholder(
                symbol: AppSection.dashboards.symbol,
                title: "No dashboards yet",
                message: "A dashboard is a grid of panels, each a SQL query over your tables shown as a number, "
                    + "table or chart."
            )
            .frame(maxHeight: DesignTokens.Metrics.rowHeight * 6)
            addButton
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview("Dashboards list") {
    let store = InMemoryDashboardStore(dashboards: [
        Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: Dashboard.humidityPanels()),
        Dashboard(slug: "energy", name: "Energy", description: "Plugs and the heat pump"),
    ])
    ControlPreviewPair {
        DashboardListView(model: DashboardListModel(store: store), onOpen: { _ in })
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
}

#Preview("Dashboards list, first run") {
    let model = DashboardListModel(store: InMemoryDashboardStore(), defaults: nil)
    ControlPreviewPair {
        DashboardListView(model: model, onOpen: { _ in })
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
}
