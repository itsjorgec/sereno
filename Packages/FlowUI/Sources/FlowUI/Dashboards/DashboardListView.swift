// DashboardListView — the Dashboards list page (D-72, DESIGN §14.1): the toolbar with the title, the count and the
// primary "Add dashboard" (D-73), then a table Name · Panels · Last updated · Description, the system table in the
// `DevicesTable` pattern (D-102): a click on a header sorts by it, a second click reverses; a row opens the way a
// Devices row does. The row menu offers Open, Rename…, Duplicate and Delete…. The empty state offers "Add dashboard".

import FlowEngine
import FlowServices
import SwiftUI

struct DashboardListView: View {
    @Bindable var model: DashboardListModel
    var onOpen: (Slug) -> Void
    @State private var selection: Slug?
    @State private var filterPresentation = TableFilterPresentation()

    typealias Column = DashboardListModel.Column

    var body: some View {
        VStack(spacing: 0) {
            SectionListHeader(
                title: AppSection.dashboards.label, search: $model.search, searchPlaceholder: "Search dashboards",
                count: model.phase == .loaded ? countLabel : nil, addNoun: "dashboard",
                addHelp: DashboardToolbar.tooltip("Add a dashboard", .addDashboard),
                addEnabled: model.phase == .loaded, onAdd: { model.sheet = .add },
                filters: { tableFilters.button }
            )
            tableFilters.bar
            if let message = model.errorMessage {
                DataErrorBanner(message: message) { model.errorMessage = nil }
            }
            table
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
            plural: "dashboards", filtered: model.isNarrowed
        )
    }

    /// The Filter button and the "Where" chips (D-103).
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: DashboardListModel.filterColumns, filters: $model.filters, presentation: $filterPresentation
        )
    }

    /// The header's sort indicator follows the model, as in Devices.
    private var sortOrder: Binding<[KeyPathComparator<DashboardSummary>]> {
        Binding(
            get: { [Self.comparator(for: model.sort.column, ascending: model.sort.ascending)] },
            set: { order in
                guard let first = order.first, let column = Self.column(for: first.keyPath) else { return }
                model.sort = .init(column: column, ascending: first.order == .forward)
            }
        )
    }

    // MARK: Table

    private var table: some View {
        let rows = model.phase == .loaded ? model.sortedSummaries : []
        return Table(of: DashboardSummary.self, selection: $selection, sortOrder: sortOrder) {
            columns
        } rows: {
            ForEach(rows) { summary in
                TableRow(summary)
            }
        }
        .contextMenu(forSelectionType: Slug.self, menu: { slugs in
            if let slug = slugs.first, let summary = model.summaries.first(where: { $0.slug == slug }) {
                menu(summary)
            }
        }, primaryAction: { slugs in
            // A click (or ↩) on a row opens the dashboard, as a Devices row opens its page.
            if let slug = slugs.first {
                onOpen(slug)
            }
        })
        .overlay {
            if rows.isEmpty {
                placeholder
            }
        }
        .accessibilityLabel("Dashboards")
    }

    @TableColumnBuilder<DashboardSummary, KeyPathComparator<DashboardSummary>>
    private var columns: some TableColumnContent<DashboardSummary, KeyPathComparator<DashboardSummary>> {
        TableColumn(Column.name.title, value: \.name) { summary in
            Text(summary.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
        }
        .width(min: Widths.nameMin, ideal: Widths.nameIdeal)
        TableColumn(Column.panels.title, value: \.panelCount) { summary in
            cellText(DataFormat.count(summary.panelCount)).monospacedDigit()
        }
        .width(min: Widths.panelsMin, ideal: Widths.panelsIdeal)
        .alignment(.numeric)
        TableColumn(Column.updated.title, value: \.updatedAt) { summary in
            cellText(DataFormat.relative(summary.updatedAt, now: Date()))
        }
        .width(min: Widths.updatedMin, ideal: Widths.updatedIdeal)
        TableColumn(Column.description.title, value: \.descriptionKey) { summary in
            cellText(summary.descriptionKey.isEmpty ? "—" : summary.descriptionKey)
        }
        .width(min: Widths.descriptionMin, ideal: Widths.descriptionIdeal)
    }

    private typealias Widths = DesignTokens.Metrics.DashboardListColumns

    private func cellText(_ text: String) -> Text {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }

    /// Loading, a failed first load, no dashboards, no matches: over the table, as in Devices.
    @ViewBuilder
    private var placeholder: some View {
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
            } else {
                SectionPlaceholder(
                    symbol: "magnifyingglass",
                    title: SectionNoMatch.title(
                        plural: "dashboards", search: model.search, hasFilters: !model.filters.isEmpty
                    ),
                    message: model.filters.isEmpty ? "Try a different search." : "Try a different search or filter."
                )
            }
        }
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

    // MARK: Sort mapping

    static func column(for keyPath: PartialKeyPath<DashboardSummary>) -> Column? {
        switch keyPath {
        case \DashboardSummary.name: .name
        case \DashboardSummary.panelCount: .panels
        case \DashboardSummary.updatedAt: .updated
        case \DashboardSummary.descriptionKey: .description
        default: nil
        }
    }

    static func comparator(for column: Column, ascending: Bool) -> KeyPathComparator<DashboardSummary> {
        let order: SortOrder = ascending ? .forward : .reverse
        return switch column {
        case .name: KeyPathComparator(\DashboardSummary.name, order: order)
        case .panels: KeyPathComparator(\DashboardSummary.panelCount, order: order)
        case .updated: KeyPathComparator(\DashboardSummary.updatedAt, order: order)
        case .description: KeyPathComparator(\DashboardSummary.descriptionKey, order: order)
        }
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
