// DataOverviewView — the Data tab's root: built-in and user tables as one table (Name · Rows · Size · Last write ·
// Retention · Created · Written by), the system table in the `DevicesTable` pattern (D-102): a click on a header
// sorts by it, a second click reverses; a row opens the way a Devices row does. "Import…" and "Add table" above it,
// a row menu Open · Export… · Retention… · Rename… · Delete… (DESIGN §10; mockup 04 `#dataOverview`, D-75).

import FlowStore
import SwiftUI

struct DataOverviewView: View {
    @Bindable var model: DataModel
    @State private var selected: String?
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
    }

    private func countLabel(shown: Int) -> String {
        SectionCount.text(
            shown: shown, total: model.summaries.count + model.builtInSummaries.count,
            singular: "table", plural: "tables", filtered: model.isOverviewNarrowed
        )
    }

    /// The Filter button and the "Where" chips (D-103).
    private var tableFilters: SectionTableFilters {
        SectionTableFilters(
            columns: DataOverviewListing.filterColumns, filters: $model.overviewFilters,
            presentation: $filterPresentation
        )
    }

    /// The header's sort indicator follows the model, as in Devices.
    private var sortOrder: Binding<[KeyPathComparator<DataOverviewRow>]> {
        Binding(
            get: {
                let column = OverviewColumn(rawValue: model.overviewSort.column) ?? .name
                return [Self.comparator(for: column, ascending: model.overviewSort.ascending)]
            },
            set: { order in
                guard let first = order.first, let column = Self.column(for: first.keyPath) else { return }
                model.overviewSort = RowSort(column: column.rawValue, ascending: first.order == .forward)
            }
        )
    }

    // MARK: Table

    private func table(_ rows: [DataOverviewRow]) -> some View {
        Table(of: DataOverviewRow.self, selection: $selected, sortOrder: sortOrder) {
            columns
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
            }
        }
        .contextMenu(forSelectionType: String.self, menu: { names in
            if let name = names.first {
                menu(name)
            }
        }, primaryAction: { names in
            // A click (or ↩) on a row opens the table, as a Devices row opens its page.
            if let name = names.first {
                Task { await model.open(name) }
            }
        })
        .overlay {
            if rows.isEmpty {
                emptyState
            }
        }
        .accessibilityLabel("Tables")
    }

    @TableColumnBuilder<DataOverviewRow, KeyPathComparator<DataOverviewRow>>
    private var columns: some TableColumnContent<DataOverviewRow, KeyPathComparator<DataOverviewRow>> {
        TableColumn(OverviewColumn.name.title, value: \.title) { row in
            nameCell(row)
        }
        .width(min: Columns.nameMin, ideal: Columns.nameIdeal)
        TableColumn(OverviewColumn.rows.title, value: \.rowCount) { row in
            cellText(DataFormat.count(row.rowCount)).monospacedDigit()
        }
        .width(min: Columns.rowsMin, ideal: Columns.rowsIdeal)
        .alignment(.numeric)
        TableColumn(OverviewColumn.size.title, value: \.sizeKey) { row in
            cellText(DataFormat.bytes(row.summary.info.sizeBytes)).monospacedDigit()
        }
        .width(min: Columns.sizeMin, ideal: Columns.sizeIdeal)
        .alignment(.numeric)
        TableColumn(OverviewColumn.lastWrite.title, value: \.lastWriteKey) { row in
            cellText(DataFormat.relative(row.summary.lastWriteAt, now: model.now()))
        }
        .width(min: Columns.lastWriteMin, ideal: Columns.lastWriteIdeal)
        TableColumn(OverviewColumn.retention.title, value: \.retentionKey) { row in
            cellText(row.isBuiltIn ? "—" : DataModel.retentionLabel(model.retentionDays(for: row.summary.name)))
        }
        .width(min: Columns.retentionMin, ideal: Columns.retentionIdeal)
        TableColumn(OverviewColumn.created.title, value: \.createdKey) { row in
            cellText(DataFormat.relative(row.summary.tableCreatedAt, now: model.now()))
        }
        .width(min: Columns.createdMin, ideal: Columns.createdIdeal)
        TableColumn(OverviewColumn.writtenBy.title, value: \.writtenByKey) { row in
            cellText(row.writers.isEmpty ? "—" : row.writers.joined(separator: ", "))
        }
        .width(min: Columns.writtenByMin, ideal: Columns.writtenByIdeal)
    }

    private typealias Columns = DesignTokens.Metrics.DataOverviewColumns

    private func nameCell(_ row: DataOverviewRow) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            // A user table's name is monospaced: it is what a Store action and SQL type. A built-in shows its title.
            Text(row.title)
                .font(row.isBuiltIn ? DesignTokens.Typography.body
                    : DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
            if row.isBuiltIn {
                BadgePill("Built-in")
            }
        }
    }

    private func cellText(_ text: String) -> Text {
        Text(text)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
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

    // MARK: Sort mapping

    static func column(for keyPath: PartialKeyPath<DataOverviewRow>) -> OverviewColumn? {
        switch keyPath {
        case \DataOverviewRow.title: .name
        case \DataOverviewRow.rowCount: .rows
        case \DataOverviewRow.sizeKey: .size
        case \DataOverviewRow.lastWriteKey: .lastWrite
        case \DataOverviewRow.retentionKey: .retention
        case \DataOverviewRow.createdKey: .created
        case \DataOverviewRow.writtenByKey: .writtenBy
        default: nil
        }
    }

    static func comparator(for column: OverviewColumn, ascending: Bool) -> KeyPathComparator<DataOverviewRow> {
        let order: SortOrder = ascending ? .forward : .reverse
        return switch column {
        case .name: KeyPathComparator(\DataOverviewRow.title, order: order)
        case .rows: KeyPathComparator(\DataOverviewRow.rowCount, order: order)
        case .size: KeyPathComparator(\DataOverviewRow.sizeKey, order: order)
        case .lastWrite: KeyPathComparator(\DataOverviewRow.lastWriteKey, order: order)
        case .retention: KeyPathComparator(\DataOverviewRow.retentionKey, order: order)
        case .created: KeyPathComparator(\DataOverviewRow.createdKey, order: order)
        case .writtenBy: KeyPathComparator(\DataOverviewRow.writtenByKey, order: order)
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
