// DataOverviewView — the Data tab's root: user tables as a sortable, searchable table (Name · Rows · Size · Last
// write · Created · Written by) with "Import…" and "Add table" and a row menu Open · Export… · Rename · Delete…
// (DESIGN §10; mockup 04 `#dataOverview`).

import FlowStore
import SwiftUI

struct DataOverviewView: View {
    @Bindable var model: DataModel
    @State private var selected: String?
    @State private var hovered: String?

    /// Column widths (mockup 04 overview `colgroup`); "Written by" takes the rest.
    private static let widths: [OverviewColumn: CGFloat] = [
        .name: 220, .rows: 96, .size: 96, .lastWrite: 130, .retention: 110, .created: 130,
    ]

    var body: some View {
        VStack(spacing: 0) {
            DataToolbar {
                Text("Data")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsMD, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                DataSearchField(
                    placeholder: "Search tables", text: $model.overviewSearch,
                    onFocusChange: { model.isEditingText = $0 }
                )
                Spacer(minLength: DesignTokens.Spacing.sp2)
                Text(countLabel)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .monospacedDigit()
                SecondaryButton("Import…") { model.isImporting = true }
                    .disabled(!model.isAvailable)
                PrimaryAddButton(noun: "table", help: "Add a table") { model.sheet = .newTable }
                    .disabled(!model.isAvailable)
            }
            if let message = model.errorMessage {
                DataErrorBanner(message: message) { model.errorMessage = nil }
            }
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(visibleRows) { summary in
                            row(summary)
                        }
                    } header: {
                        header
                    }
                }
                .frame(minWidth: 0, alignment: .leading)
            }
            .overlay {
                if visibleRows.isEmpty {
                    emptyState
                }
            }
        }
    }

    private var countLabel: String {
        let count = model.summaries.count + model.builtInSummaries.count
        return count == 1 ? "1 table" : "\(count) tables"
    }

    /// Built-in and user tables as one list, sorted together by the active column (D-75).
    private var visibleRows: [UserTableSummary] {
        Self.combined(
            builtIn: model.visibleBuiltInSummaries, user: model.visibleSummaries, sort: model.overviewSort,
            writers: model.writers, retention: model.retentionByTable
        )
    }

    /// `builtIn` and `user` merged and ordered by `sort` exactly as `DataModel.visibleSummaries` orders alone.
    static func combined(
        builtIn: [UserTableSummary], user: [UserTableSummary], sort: RowSort, writers: [String: [String]],
        retention: [String: Int]
    ) -> [UserTableSummary] {
        let column = OverviewColumn(rawValue: sort.column) ?? .name
        /// The Name column orders by what the row shows ("Device events"), not by the internal table name.
        func title(_ summary: UserTableSummary) -> String {
            BuiltInTable.title(of: summary.name)
        }
        let sorted = (builtIn + user).sorted { lhs, rhs in
            if column == .name {
                let order = title(lhs).caseInsensitiveCompare(title(rhs))
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                return lhs.name < rhs.name
            }
            return DataModel.overviewOrder(lhs, rhs, by: column, writers: writers, retention: retention)
                ?? (lhs.name < rhs.name)
        }
        return sort.ascending ? sorted : sorted.reversed()
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 0) {
            ForEach(OverviewColumn.allCases, id: \.self) { column in
                Button {
                    model.toggleOverviewSort(column)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.sp1) {
                        Text(column.title).lineLimit(1)
                        if model.overviewSort.column == column.rawValue {
                            Image(systemName: model.overviewSort.ascending ? "arrow.up" : "arrow.down")
                                .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                                .foregroundStyle(DesignTokens.Colors.accent)
                        }
                    }
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                    .foregroundStyle(model.overviewSort.column == column.rawValue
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

    private func alignment(_ column: OverviewColumn) -> Alignment {
        column == .rows || column == .size ? .trailing : .leading
    }

    // MARK: Rows

    private func row(_ summary: UserTableSummary) -> some View {
        let now = model.now()
        let writers = model.writers[summary.name] ?? []
        return HStack(spacing: 0) {
            cell(.name) {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text(model.title(of: summary.name))
                        .font(BuiltInTable.isBuiltIn(summary.name)
                            ? DesignTokens.Typography.ui(DesignTokens.Typography.fsMD)
                            : DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    if BuiltInTable.isBuiltIn(summary.name) {
                        BadgePill("Built-in")
                    }
                }
            }
            cell(.rows) { secondary(DataFormat.count(summary.info.rowCount)).monospacedDigit() }
            cell(.size) { secondary(DataFormat.bytes(summary.info.sizeBytes)).monospacedDigit() }
            cell(.lastWrite) { secondary(DataFormat.relative(summary.lastWriteAt, now: now)) }
            cell(.retention) {
                secondary(BuiltInTable.isBuiltIn(summary.name)
                    ? "—" : DataModel.retentionLabel(model.retentionDays(for: summary.name)))
            }
            cell(.created) { secondary(DataFormat.relative(summary.tableCreatedAt, now: now)) }
            cell(.writtenBy) {
                if writers.isEmpty {
                    secondary("—")
                } else {
                    Text(writers.joined(separator: ", "))
                        .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
        }
        .padding(.vertical, DataDensity.comfortable.verticalPadding)
        .background(rowBackground(summary.name))
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? summary.name : (hovered == summary.name ? nil : hovered) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { Task { await model.open(summary.name) } })
        .onTapGesture { selected = summary.name }
        .contextMenu { menu(summary) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Open") { Task { await model.open(summary.name) } }
    }

    @ViewBuilder
    private func rowBackground(_ name: String) -> some View {
        if selected == name {
            AccentSoftFill()
        } else if hovered == name {
            DesignTokens.Colors.surfaceHover
        } else {
            Color.clear
        }
    }

    private func cell(_ column: OverviewColumn, @ViewBuilder content: () -> some View) -> some View {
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
    private func menu(_ summary: UserTableSummary) -> some View {
        Button("Open") { Task { await model.open(summary.name) } }
        Menu("Export…") {
            ForEach(DataExportFormat.allCases, id: \.self) { format in
                Button(format.label) { export(summary.name, format) }
            }
        }
        if !BuiltInTable.isBuiltIn(summary.name) {
            Button("Retention…") { model.sheet = .retention(summary.name) }
            Button("Rename…") { model.sheet = .rename(summary.name) }
            Divider()
            Button("Delete…", role: .destructive) { model.sheet = .deleteTable(summary.name) }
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

    private var emptyState: some View {
        VStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: AppSection.data.symbol)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 2))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(model.summaries.isEmpty ? "No tables yet" : "No tables match “\(model.overviewSearch)”")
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
