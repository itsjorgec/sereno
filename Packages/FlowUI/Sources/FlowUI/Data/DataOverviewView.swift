// DataOverviewView — the Data tab's root: built-in and user tables as one table (Name · Rows · Size · Last write ·
// Retention · Created · Written by), drawn by `SectionGrid` (D-106) in the system table's look (D-102): a click on a
// header sorts by it, a second click reverses; one click on a row opens it (↩ opens the selected one). "Import…" and
// "Add table" above it, a row menu Open · Export… · Retention… · Rename… · Delete… (DESIGN §10; mockup 04
// `#dataOverview`, D-75); a built-in row offers Open and Export… only.

import FlowStore
import SwiftUI

struct DataOverviewView: View {
    @Bindable var model: DataModel
    @State private var filterPresentation = TableFilterPresentation()

    var body: some View {
        let rows = model.overviewRows
        VStack(spacing: 0) {
            SectionListHeader(
                title: "Data", search: $model.overviewSearch, searchPlaceholder: "Search tables",
                count: countLabel(shown: rows.count), addNoun: "table", addHelp: "Add a table",
                addEnabled: model.isAvailable, onAdd: { model.sheet = .newTable },
                onSearchFocusChange: { model.isEditingText = $0 },
                filters: { tableFilters.button },
                secondary: {
                    SecondaryButton("Import…") { model.isImporting = true }
                        .disabled(!model.isAvailable)
                }
            )
            tableFilters.bar
            if let message = model.errorMessage {
                DataErrorBanner(message: message) { model.errorMessage = nil }
            }
            table(rows)
        }
        // The Data key commands act on an open table only, so the overview needs no key guard: the grid stands down
        // by itself while a menu is open (`SectionGrid`). The header menus draw over the toolbar, chips and table,
        // never clipped by its scroll view (D-106); leaving
        // the overview (a table opens, the section goes) closes the open one.
        .tableHeaderMenuHost(model.overviewHeaderMenus)
        .onChange(of: model.sheet != nil || model.isImporting) { model.overviewHeaderMenus.dismiss() }
    }

    private func countLabel(shown: Int) -> String {
        SectionCount.text(
            shown: shown, total: model.summaries.count + model.builtInSummaries.count,
            singular: "table", plural: "tables", filtered: model.isOverviewNarrowed
        )
    }

    /// The Filter button and the "Where" chips (D-103): the editor's "is any of" / "is none of" show the value
    /// checklist, and a chip reopens its column's header menu, or the editor for Built-in, which has no header (D-106).
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: DataOverviewListing.filterColumns, filters: $model.overviewFilters,
            presentation: $filterPresentation,
            values: { [model] in await model.overviewValues($0) },
            reopen: { [model] in model.overviewHeaderMenus.requestOpen($0.column) }
        )
    }

    /// Every header's menu (D-106): sort, and filter by the column's values or a condition. The button reads the model
    /// in the header cell's own body, so a filter or sort change redraws no row.
    private var headerMenu: (String, Bool) -> AnyView {
        let model = model
        return { id, hovered in
            guard let column = OverviewColumn(rawValue: id), let filter = DataOverviewGrid.filterColumn(for: id) else {
                return AnyView(EmptyView())
            }
            return AnyView(TableHeaderMenuButton(
                column: filter, isHeaderHovered: hovered,
                sort: SectionTableHeaderMenu.sort(
                    column: id, sortedColumn: DataOverviewGrid.gridSort(model.overviewSort).column,
                    ascending: model.overviewSort.ascending
                ),
                filters: model.overviewFilters,
                values: { [model] in await model.overviewValues($0) },
                onSort: { [model] in model.sortOverview(by: column, ascending: $0) },
                onApply: { [model] in model.replaceOverviewFilters(on: id, with: $0) }
            ))
        }
    }

    /// The header's sort follows the model (D-102); the mapping is `DataOverviewGrid`'s.
    private var sort: Binding<SectionGridSort> {
        Binding(
            get: { DataOverviewGrid.gridSort(model.overviewSort) },
            set: { grid in
                if let sort = DataOverviewGrid.rowSort(grid), sort != model.overviewSort {
                    model.overviewSort = sort
                }
            }
        )
    }

    // MARK: Table

    /// One click on a row (or ↩ on the selected one) opens the table: the overview is a drill-down list (D-106).
    private func table(_ rows: [DataOverviewRow]) -> some View {
        SectionGrid(
            "Tables",
            rows: rows,
            columns: DataOverviewGrid.columns,
            sort: sort,
            selection: $model.overviewSelection,
            activation: .singleClick,
            onOpen: { [model] name in Task { await model.open(name) } },
            columnWidths: $model.overviewColumnWidths,
            headerAccessory: headerMenu,
            rowMenu: { AnyView(menu($0.id)) },
            emptyState: rows.isEmpty ? AnyView(emptyState) : nil,
            // D-141: "Filter for …" / "Exclude …" on a right-clicked cell.
            quickFilter: SectionGridQuickFilter(
                columns: DataOverviewListing.filterColumns, value: DataOverviewListing.filterValue(of:column:),
                filters: $model.overviewFilters
            )
        )
    }

    @ViewBuilder
    private func menu(_ name: String) -> some View {
        Button("Open") { Task { await model.open(name) } }
        Menu("Export…") {
            ForEach(DataExportFormat.allCases, id: \.self) { format in
                Button(format.label) { export(name, format) }
            }
        }
        if !BuiltInTable.isBuiltIn(name) {
            Button("Retention…") { model.sheet = .retention(name) }
            Button("Rename…") { model.sheet = .rename(name) }
            Divider()
            Button("Delete…", role: .destructive) { model.sheet = .deleteTable(name) }
        }
    }

    private func export(_ table: String, _ format: DataExportFormat) {
        Task {
            do {
                let (data, filename) = try await model.export(table: table, format: format, filtered: false)
                model.pendingExport = DataExport(data: data, filename: filename, format: format)
            } catch {
                model.errorMessage = "Could not export \(table): \(error)"
            }
        }
    }

    // MARK: Empty

    /// "No tables yet", or what narrowed the list to nothing: the search, the filters, or both.
    private var noMatchTitle: String {
        if model.summaries.isEmpty {
            return "No tables yet"
        }
        return SectionNoMatch.title(
            plural: "tables", search: model.overviewSearch, hasFilters: !model.overviewFilters.isEmpty
        )
    }

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: AppSection.data.symbol)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 2))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(noMatchTitle)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            if model.summaries.isEmpty {
                Text("A Store action creates its table on its first write. You can also create or import one.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(DesignTokens.Spacing.sp6)
        .allowsHitTesting(false)
    }
}
