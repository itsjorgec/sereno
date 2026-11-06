// DataOverviewGrid — the Data overview's columns on `SectionGrid` (D-106) and the one mapping between a column id,
// the model's sort (`DataModel.overviewSort`, a `RowSort` whose column is `OverviewColumn.rawValue`) and the D-103
// filter column of the same id. Built-in has a filter column but no header (it is the pill after the name).

import FlowStore
import SwiftUI

enum DataOverviewGrid {
    // MARK: Column mapping (column id = sort column = `TableFilterColumn.id`)

    /// The header's sort for the model's sort; an unknown column shows as Name.
    static func gridSort(_ sort: RowSort) -> SectionGridSort {
        let column = OverviewColumn(rawValue: sort.column) ?? .name
        return SectionGridSort(column: column.rawValue, ascending: sort.ascending)
    }

    /// The model's sort for a header click; `nil` for a column id the overview does not have.
    static func rowSort(_ grid: SectionGridSort) -> RowSort? {
        guard let column = OverviewColumn(rawValue: grid.column) else { return nil }
        return RowSort(column: column.rawValue, ascending: grid.ascending)
    }

    /// The D-103 filter column behind a header (D-106's header menu filters through it).
    static func filterColumn(for columnID: String) -> TableFilterColumn? {
        DataOverviewListing.filterColumns.first { $0.id == columnID }
    }

    // MARK: Columns

    private typealias Widths = DesignTokens.Metrics.DataOverviewColumns

    /// Name · Rows · Size · Last write · Retention · Created · Written by (DESIGN §10). Every cell reads its row only.
    @MainActor static let columns: [SectionGridColumn<DataOverviewRow>] = [
        SectionGridColumn(
            OverviewColumn.name.title, id: OverviewColumn.name.rawValue, width: (Widths.nameMin, Widths.nameIdeal)
        ) { row in
            DataOverviewNameCell(title: row.title, isBuiltIn: row.isBuiltIn)
        },
        SectionGridColumn(
            OverviewColumn.rows.title, id: OverviewColumn.rows.rawValue, width: (Widths.rowsMin, Widths.rowsIdeal),
            alignment: .numeric
        ) { row in
            SectionGridText(row.rowsText, isNumeric: true)
        },
        SectionGridColumn(
            OverviewColumn.size.title, id: OverviewColumn.size.rawValue, width: (Widths.sizeMin, Widths.sizeIdeal),
            alignment: .numeric
        ) { row in
            SectionGridText(row.sizeText, isNumeric: true)
        },
        SectionGridColumn(
            OverviewColumn.lastWrite.title, id: OverviewColumn.lastWrite.rawValue,
            width: (Widths.lastWriteMin, Widths.lastWriteIdeal)
        ) { row in
            SectionGridText(row.lastWriteText)
        },
        SectionGridColumn(
            OverviewColumn.retention.title, id: OverviewColumn.retention.rawValue,
            width: (Widths.retentionMin, Widths.retentionIdeal)
        ) { row in
            SectionGridText(row.retentionCellText)
        },
        SectionGridColumn(
            OverviewColumn.created.title, id: OverviewColumn.created.rawValue,
            width: (Widths.createdMin, Widths.createdIdeal)
        ) { row in
            SectionGridText(row.createdText)
        },
        SectionGridColumn(
            OverviewColumn.writtenBy.title, id: OverviewColumn.writtenBy.rawValue,
            width: (Widths.writtenByMin, Widths.writtenByIdeal)
        ) { row in
            SectionGridText(row.writtenByText)
        },
    ]
}

/// The Name cell: a user table's name monospaced (what a Store action and SQL type), a built-in's title in the body
/// font followed by the "Built-in" pill.
private struct DataOverviewNameCell: View {
    let title: String
    let isBuiltIn: Bool
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(title)
                .font(isBuiltIn ? DesignTokens.Typography.body
                    : DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            if isBuiltIn {
                BadgePill("Built-in")
            }
            Spacer(minLength: 0)
        }
    }
}
