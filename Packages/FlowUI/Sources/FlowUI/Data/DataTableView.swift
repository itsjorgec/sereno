// DataTableView — one table (DESIGN §10 "Table view"; mockup 04 `#dataTableView`): breadcrumb `Data › <table> ▾`
// with row count/size/last write, the grid toolbar (Filter, quick search, Columns, Density, Query, Export), the query
// bar in query mode, filter chips, the grid and the footer with range, filtered count, page size and paging.

import FlowStore
import SwiftUI

struct DataTableView: View {
    @Bindable var model: DataModel
    @State private var showsFilterEditor = false
    @State private var editingFilter: RowFilter?
    @State private var showsColumns = false
    @State private var searchText = ""

    var body: some View {
        VStack(spacing: 0) {
            breadcrumb
            gridToolbar
            if model.isQueryMode {
                DataQueryBar(model: model)
            } else if !model.grid.filters.isEmpty {
                filterBar
            }
            if let message = model.errorMessage {
                DataErrorBanner(message: message) { model.errorMessage = nil }
            }
            DataGrid(model: model)
            footer
        }
        .onAppear { searchText = model.grid.search }
    }

    // MARK: Breadcrumb

    private var breadcrumb: some View {
        DataToolbar {
            Button {
                Task { await model.open(nil) }
            } label: {
                Text("Data").font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.accent)
            }
            .buttonStyle(TextButtonStyle())
            .accessibilityLabel("Back to all tables")
            Text("›").font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.textTertiary)
            Menu {
                ForEach(model.builtInSummaries + model.summaries) { summary in
                    Button {
                        Task { await model.open(summary.name) }
                    } label: {
                        if summary.name == model.openTable {
                            Label(model.title(of: summary.name), systemImage: "checkmark")
                        } else {
                            Text(model.title(of: summary.name))
                        }
                    }
                }
            } label: {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(model.openTable.map(model.title(of:)) ?? "")
                        .font(model.isBuiltIn
                            ? DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium)
                            : DesignTokens.Typography.mono(DesignTokens.Typography.fsMD).weight(.medium))
                    Image(systemName: "chevron.down")
                        .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Switch table")
            Text(meta)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if model.isBuiltIn {
                Chip("Read-only", style: .neutral)
            } else {
                SecondaryButton("Delete table…") {
                    if let table = model.openTable {
                        model.sheet = .deleteTable(table)
                    }
                }
            }
        }
    }

    private var meta: String {
        guard let summary = model.openSummary else { return "" }
        let rows = summary.info.rowCount == 1 ? "1 row" : "\(DataFormat.count(summary.info.rowCount)) rows"
        return "\(rows) · \(DataFormat.bytes(summary.info.sizeBytes)) · last write "
            + DataFormat.relative(summary.lastWriteAt, now: model.now())
    }

    // MARK: Grid toolbar

    private var gridToolbar: some View {
        DataToolbar {
            if !model.isQueryMode {
                SecondaryButton("Filter", systemImage: "line.3.horizontal.decrease") {
                    editingFilter = nil
                    showsFilterEditor = true
                }
                .popover(isPresented: $showsFilterEditor) {
                    DataFilterEditor(columns: model.columns.map(GridColumn.init), filter: editingFilter) { filter in
                        showsFilterEditor = false
                        Task { await model.applyFilter(filter) }
                    }
                }
                DataSearchField(
                    placeholder: "Search rows", text: $searchText,
                    onFocusChange: { model.isEditingText = $0 },
                    onSubmit: { Task { await model.setSearch(searchText) } }
                )
                .task(id: searchText) {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard searchText != model.grid.search else { return }
                    await model.setSearch(searchText)
                }
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            if !model.isQueryMode {
                SecondaryButton("Columns", systemImage: "rectangle.split.3x1") { showsColumns = true }
                    .popover(isPresented: $showsColumns) { DataColumnsPopover(model: model) }
                SegmentedControl(
                    selection: Binding(get: { model.grid.density }, set: { model.setDensity($0) }),
                    options: DataDensity.allCases, accessibilityLabel: "Row density"
                ) { $0.label }
                    .fixedSize()
            }
            queryToggle
            if let table = model.openTable, !model.isBuiltIn {
                SecondaryButton("Retention…") { model.sheet = .retention(table) }
            }
            exportMenu
        }
    }

    private var queryToggle: some View {
        Button {
            model.setQueryMode(!model.isQueryMode)
        } label: {
            Label("Query", systemImage: "terminal")
        }
        .buttonStyle(model.isQueryMode ? AnyButtonStyle(PrimaryButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle()))
        .accessibilityLabel(model.isQueryMode ? "Leave query mode" : "Query mode")
        .accessibilityAddTraits(model.isQueryMode ? .isSelected : [])
    }

    private var exportMenu: some View {
        Menu {
            if let table = model.openTable {
                let filtered = !model.grid.query.isUnfiltered
                ForEach(DataExportFormat.allCases, id: \.self) { format in
                    Section(format.label) {
                        if filtered {
                            Button("\(format.label) — filtered rows (\(DataFormat.count(matching)))") {
                                export(table, format, filtered: true)
                            }
                        }
                        Button("\(format.label) — all rows") { export(table, format, filtered: false) }
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text("Export")
                Image(systemName: "chevron.down").font(DesignTokens.Typography.ui(DataMetrics.badgeSize))
            }
        }
        .menuStyle(.button)
        .buttonStyle(SecondaryButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isQueryMode)
    }

    private var matching: Int {
        model.page?.matchingCount ?? 0
    }

    private func export(_ table: String, _ format: DataExportFormat, filtered: Bool) {
        Task {
            do {
                let (data, filename) = try await model.export(table: table, format: format, filtered: filtered)
                model.pendingExport = DataExport(data: data, filename: filename, format: format)
            } catch {
                model.errorMessage = "Could not export \(table): \(error)"
            }
        }
    }

    // MARK: Filter chips

    private var filterBar: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text("Where")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ChipRow {
                ForEach(model.grid.filters) { filter in
                    DataFilterChip(filter: filter, caption: model.caption(for: filter)) {
                        editingFilter = filter
                        showsFilterEditor = true
                    } onRemove: {
                        Task { await model.removeFilter(filter.id) }
                    }
                }
            }
            Spacer(minLength: 0)
            TextButton("Clear") {
                Task {
                    for filter in model.grid.filters {
                        model.grid.removeFilter(filter.id)
                    }
                    await model.reloadPage()
                }
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .background(DesignTokens.Colors.surfaceSunken)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if model.isQueryMode {
                Text(queryFooter)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
            } else {
                pagingFooter
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .frame(minHeight: DesignTokens.Metrics.toolbarHeight)
        .background(DesignTokens.Colors.surface)
        .overlay(alignment: .top) { DesignTokens.Colors.border.frame(height: 1) }
    }

    private var queryFooter: String {
        guard let result = model.queryResult else { return "Run a query to see its rows here." }
        let rows = result.rows.count == 1 ? "1 row" : "\(DataFormat.count(result.rows.count)) rows"
        return result.isTruncated ? "First \(rows) shown" : rows
    }

    @ViewBuilder
    private var pagingFooter: some View {
        let page = model.page
        Text(DataFormat.range(offset: model.grid.offset, shown: page?.rows.count ?? 0, matching: matching))
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .monospacedDigit()
        if let page, page.matchingCount != page.totalCount {
            Text("filtered from \(DataFormat.count(page.totalCount))")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        PopupButton(
            selection: Binding(get: { model.grid.pageSize }, set: { size in
                if let size {
                    Task { await model.setPageSize(size) }
                }
            }),
            items: GridState.pageSizes.map { PopupItem($0, title: "\($0) rows") },
            accessibilityLabel: "Rows per page"
        )
        .fixedSize()
        Spacer(minLength: 0)
        if !model.selection.isEmpty {
            Text("\(model.selection.count) selected")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.accent)
                .monospacedDigit()
            if !model.isBuiltIn {
                SecondaryButton("Delete rows…") { model.sheet = .deleteRows }
            }
        }
        SecondaryButton("Prev") { Task { await model.setPage(model.grid.pageIndex - 1) } }
            .disabled(!model.grid.canGoBack())
        SecondaryButton("Next") { Task { await model.setPage(model.grid.pageIndex + 1) } }
            .disabled(!model.grid.canGoForward(matching: matching))
    }
}

/// A type-erased button style, so a toggle can switch between primary and secondary chrome.
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView

    init(_ style: some ButtonStyle) {
        make = { AnyView(style.makeBody(configuration: $0)) }
    }

    func makeBody(configuration: Configuration) -> some View {
        make(configuration)
    }
}

/// One `column · operator · value` chip (mockup 04 `.fchip`).
struct DataFilterChip: View {
    let filter: RowFilter
    /// Product words set with the filter ("device is Dining Lights"); the raw column and value otherwise.
    var caption: DataFilterCaption?
    var onEdit: () -> Void
    var onRemove: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Button(action: onEdit) {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(columnText).font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    Text(filter.op.label).font(DesignTokens.Typography.subtitle).opacity(0.7)
                    if filter.op.valueCount > 0 {
                        Text(valueText)
                            .font(caption == nil ? DesignTokens.Typography.mono(DesignTokens.Typography.fsSM)
                                : DesignTokens.Typography.subtitle)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit filter \(columnText) \(filter.op.label) \(valueText)")
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove filter on \(columnText)")
        }
        .foregroundStyle(DesignTokens.Colors.accent)
        .padding(.leading, DesignTokens.Spacing.sp2)
        .padding(.trailing, DesignTokens.Spacing.sp1)
        .frame(minHeight: ControlDensity.dense.height)
        .background(DesignTokens.Colors.accentSoft(for: colorScheme), in: Capsule())
    }

    private var columnText: String {
        caption?.column ?? filter.column
    }

    private var valueText: String {
        if let caption {
            return caption.value
        }
        return filter.op.valueCount == 2 ? "\(filter.value) – \(filter.secondValue)" : filter.value
    }
}
