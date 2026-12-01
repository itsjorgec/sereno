// DashboardListView — the Dashboards list page (D-72, DESIGN §14.1): the toolbar with the title, the count and the
// primary "Add dashboard" (D-73), then a table Name · Panels · Last updated · Description drawn by `SectionGrid`
// (D-106) in the system table's look (D-102): a click on a header sorts by it, a second click reverses; one click on a
// row opens it (↩ opens the selected one). The row menu offers Open, Rename…, Duplicate and Delete…. The empty state
// offers "Add dashboard".

import FlowEngine
import FlowServices
import SwiftUI

struct DashboardListView: View {
    @Bindable var model: DashboardListModel
    var onOpen: (Slug) -> Void
    @State private var filterPresentation = TableFilterPresentation()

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
        // The header menus draw over the toolbar, chips and table, never clipped by its scroll view (D-106); opening a
        // dashboard or leaving the section takes the list away and closes the open one.
        .tableHeaderMenuHost(model.headerMenus)
        .background(DesignTokens.Colors.surface)
        .task { await model.load() }
        .onChange(of: model.sheet != nil) { model.headerMenus.dismiss() }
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

    /// The Filter button and the "Where" chips (D-103): the editor's "is any of" / "is none of" show the value
    /// checklist, and a chip reopens its column's header menu (D-106).
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: DashboardListModel.filterColumns, filters: $model.filters, presentation: $filterPresentation,
            values: { [model] in await model.headerValues($0) },
            reopen: { [model] in model.headerMenus.requestOpen($0.column) }
        )
    }

    /// Every header's menu (D-106): sort, and filter by the column's values or a condition. The button reads the model
    /// in the header cell's own body, so a filter or sort change redraws no row.
    private var headerMenu: (String, Bool) -> AnyView {
        let model = model
        return { id, hovered in
            guard let column = DashboardListModel.Column(rawValue: id),
                  let filter = DashboardListGrid.filterColumn(for: id)
            else { return AnyView(EmptyView()) }
            return AnyView(TableHeaderMenuButton(
                column: filter, isHeaderHovered: hovered,
                sort: SectionTableHeaderMenu.sort(
                    column: id, sortedColumn: model.sort.column.rawValue, ascending: model.sort.ascending
                ),
                filters: model.filters,
                values: { [model] in await model.headerValues($0) },
                onSort: { [model] ascending in
                    let sort = DashboardListModel.Sort(column: column, ascending: ascending)
                    if sort != model.sort {
                        model.sort = sort
                    }
                },
                onApply: { [model] in model.replaceFilters(on: id, with: $0) }
            ))
        }
    }

    /// The header's sort follows the model (D-102); the mapping is `DashboardListGrid`'s.
    private var sort: Binding<SectionGridSort> {
        Binding(
            get: { DashboardListGrid.gridSort(model.sort) },
            set: { grid in
                if let sort = DashboardListGrid.listSort(grid), sort != model.sort {
                    model.sort = sort
                }
            }
        )
    }

    // MARK: Table

    /// One click on a row (or ↩ on the selected one) opens the dashboard: the list is a drill-down (D-106).
    private var table: some View {
        let rows = model.phase == .loaded ? model.rows : []
        return SectionGrid(
            "Dashboards",
            rows: rows,
            columns: DashboardListGrid.columns,
            sort: sort,
            selection: $model.selection,
            activation: .singleClick,
            onOpen: onOpen,
            columnWidths: $model.columnWidths,
            headerAccessory: headerMenu,
            rowMenu: { AnyView(menu($0.summary)) },
            emptyState: rows.isEmpty ? AnyView(placeholder) : nil,
            // D-141: "Filter for …" / "Exclude …" on a right-clicked cell.
            quickFilter: SectionGridQuickFilter(
                columns: DashboardListModel.filterColumns,
                value: { DashboardListModel.filterValue(of: $0.summary, column: $1) },
                filters: $model.filters
            )
        )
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
        if model.showsHomes {
            homeMenu(summary)
        }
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

    /// D-160: each home by name, a separator, "All homes"; the current one is checked. Hidden with one home.
    private func homeMenu(_ summary: DashboardSummary) -> some View {
        Menu("Home") {
            ForEach(model.homes.filter { !$0.isMissing || $0.id == summary.homeID }) { home in
                homeItem(home.name, home: home.id, summary: summary)
            }
            Divider()
            homeItem(DashboardListModel.allHomesTitle, home: nil, summary: summary)
        }
    }

    private func homeItem(_ title: String, home: HomeID?, summary: DashboardSummary) -> some View {
        Toggle(title, isOn: Binding(
            get: { summary.homeID == home },
            set: { isOn in
                guard isOn else { return }
                Task {
                    do {
                        try await model.setHome(summary.slug, to: home)
                    } catch {
                        model.errorMessage = "Could not change the home of “\(summary.name)”: \(error)"
                    }
                }
            }
        ))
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
