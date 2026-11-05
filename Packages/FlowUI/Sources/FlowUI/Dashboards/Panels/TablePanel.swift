// TablePanel — a read-only result grid built from the Data tab's `DataGridHeaderCell` and `DataGridCell`
// (ADR 0031 §4). `DataGrid` itself is bound to `DataModel` (its query result is private), so the panel reuses its
// cells rather than the whole view: no sorting, selection or row menu; columns resize and JSON cells expand.
// The grid sits in a `TopLeadingScrollView` (`Controls/TopLeadingScrollView.swift`), so a result smaller than the card
// body starts at its top-leading
// corner instead of being centred, and columns keep their natural widths from the leading edge.

import FlowEngine
import FlowStore
import SwiftUI

struct TablePanel: View {
    let table: PanelData.Table
    @State private var grid = GridState()
    @State private var expanded: Set<String> = []

    private var columns: [GridColumn] {
        table.columns.map { GridColumn(name: $0.name, type: $0.type) }
    }

    var body: some View {
        let columns = columns
        TopLeadingScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(table.rows.indices, id: \.self) { index in
                        row(index, columns: columns)
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(columns) { column in
                            DataGridHeaderCell(
                                column: column, width: grid.width(of: column), badge: nil, isFrozen: false,
                                onSort: { _ in }, onResize: { grid.resize(column.name, to: $0) },
                                onResetWidth: { grid.widths[column.name] = nil }
                            )
                        }
                    }
                }
            }
        }
        .background(DesignTokens.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .accessibilityLabel(PanelText.summary(.table(table)))
    }

    private func row(_ index: Int, columns: [GridColumn]) -> some View {
        let values = table.rows[index]
        return HStack(spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { columnIndex, column in
                let key = "\(index):\(column.name)"
                DataGridCell(
                    value: values.indices.contains(columnIndex) ? values[columnIndex] : .null,
                    column: column, density: grid.density, isExpanded: expanded.contains(key), showsCopy: false,
                    onToggleExpand: {
                        if expanded.contains(key) {
                            expanded.remove(key)
                        } else {
                            expanded.insert(key)
                        }
                    }
                )
                .frame(width: grid.width(of: column), alignment: .topLeading)
                .background(alignment: .trailing) {
                    DesignTokens.Colors.border.frame(width: DesignTokens.Metrics.hairline)
                }
            }
        }
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline) }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Table") {
    ControlPreviewPair {
        TablePanel(table: PanelPreviewData.table)
            .frame(height: 200)
    }
}
