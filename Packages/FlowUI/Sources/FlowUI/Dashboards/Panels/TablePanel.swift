// TablePanel — a read-only result grid built from the Data tab's `DataGridHeaderCell` and `DataGridCell`
// (ADR 0031 §4). `DataGrid` itself is bound to `DataModel` (its query result is private), so the panel reuses its
// cells and their system-table chrome (`DataGridLook`, D-102) rather than the whole view: no selection or row menu;
// a header click sorts the shown rows in memory (`DataGridResultSort`), columns resize and JSON cells expand.
// The grid sits in a `TopLeadingScrollView` (`Controls/TopLeadingScrollView.swift`), so a result smaller than the card
// body starts at its top-leading
// corner instead of being centred, and columns keep their natural widths from the leading edge. The grid sorts the
// whole result but draws only the first `dashboardTableRows` (200) rows (D-120); the card footer says so.

import FlowEngine
import FlowStore
import SwiftUI

struct TablePanel: View, Equatable {
    let table: PanelData.Table
    @State private var grid = GridState()
    @State private var expanded: Set<String> = []
    @State private var sort: ResultSort?
    @State private var orders = TableOrderCache()

    /// The data only: sort, widths and expanded cells are this view's own state.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.table == rhs.table
    }

    private var columns: [GridColumn] {
        table.columns.map { GridColumn(name: $0.name, type: $0.type) }
    }

    var body: some View {
        #if DEBUG
            let _ = DashboardProbe.hit(.tables) // swiftlint:disable:this redundant_discardable_let
        #endif
        let columns = columns
        TopLeadingScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    let order = orders.order(table, by: sort)
                    ForEach(PanelText.drawnRows(order), id: \.self) {
                        row($0, columns: columns)
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                            DataGridHeaderCell(
                                column: column, width: grid.width(of: column), badge: sort?.badge(for: column.name),
                                allowsSecondarySort: false,
                                onSort: { _ in sort = ResultSort.toggled(sort, column: column.name) },
                                onResize: { grid.resize(column.name, to: $0) },
                                onResetWidth: { grid.widths[column.name] = nil }
                            )
                            .dataGridCellChrome(
                                isFirst: index == 0, isLast: index == columns.count - 1, showsSeparator: false
                            )
                        }
                    }
                    .background(DesignTokens.Colors.surface)
                }
            }
        }
        .background(DesignTokens.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .accessibilityLabel(PanelText.summary(.table(table)))
    }

    private func row(_ index: Int, columns: [GridColumn]) -> some View {
        let values = table.rows[index]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { columnIndex, column in
                let key = "\(index):\(column.name)"
                DataGridCell(
                    value: values.indices.contains(columnIndex) ? values[columnIndex] : .null,
                    column: column, density: grid.density, isExpanded: expanded.contains(key), showsCopy: false,
                    isFirstColumn: columnIndex == 0,
                    onToggleExpand: {
                        if expanded.contains(key) {
                            expanded.remove(key)
                        } else {
                            expanded.insert(key)
                        }
                    }
                )
                .frame(width: grid.width(of: column), alignment: .topLeading)
                .dataGridCellChrome(isFirst: columnIndex == 0, isLast: columnIndex == columns.count - 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The table panel's row order, kept until the rows or the sort change: the panel's body re-runs on every tick of a
/// column resize and every expanded cell, and sorting 1,000 rows by a text column takes about 14 ms in a debug build
/// (dash-perf, 2026-11-14). A plain reference held in `@State`, read and filled during the body; never observed.
@MainActor
final class TableOrderCache {
    private var key: (table: PanelData.Table, sort: ResultSort?)?
    private var cached: [Int] = []

    func order(_ table: PanelData.Table, by sort: ResultSort?) -> [Int] {
        if let key, key.sort == sort, key.table == table {
            return cached
        }
        #if DEBUG
            _ = DashboardProbe.hit(.tableOrders)
        #endif
        cached = DataGridResultSort.order(table.rows, columns: table.columns.map(\.name), by: sort)
        key = (table, sort)
        return cached
    }
}

#Preview("Table") {
    ControlPreviewPair {
        TablePanel(table: PanelPreviewData.table)
            .frame(height: 200)
    }
}
