// SectionGridExpansion — per-row expansion for `SectionGrid` (D-135): a section passes the set of open row ids and,
// per row, a small nested table (`SectionGridDetail`: plain text columns, rows, the line shown when it has none). An
// expandable row draws a disclosure chevron before its first cell; an open row is followed by the nested table,
// indented
// by one chevron gutter, in the D-102 look: a title line, then its rows, which are keyboard stops like any row (↑ ↓
// visit them, ↩ or the table's open gesture opens one, ← goes back to the row). The nested table has no header menus,
// no sort, no filter and no editing. Rows of the closing group (D-84) can expand too.
//
// The nested rows are values (`Equatable`), so they redraw only when their text, their selection or the column layout
// changes, like `SectionGridRow`.

import SwiftUI

/// What a section passes to `SectionGrid` to let its rows open (D-135).
struct SectionGridExpansion<Row: Identifiable> {
    /// The open rows; the section owns it, so it survives sorting, searching and reloads.
    let expanded: Binding<Set<Row.ID>>
    /// The nested table under `row` while it is open.
    let detail: @MainActor (Row) -> SectionGridDetail
    /// What VoiceOver says for the row ("Consumption") and its count ("3 devices"): "Consumption, expanded, 3 devices".
    let spokenName: @MainActor (Row) -> String
    let spokenCount: @MainActor (Row) -> String
    /// ↩ or the table's open gesture on a nested row: the row's id and the nested row's id.
    let onOpenDetail: @MainActor (Row.ID, String) -> Void
}

/// A nested table: plain text columns, rows, and the one line that stands in when there is no row.
struct SectionGridDetail: Equatable {
    struct Column: Equatable, Identifiable {
        let id: String
        let title: String
        /// A fixed width; `nil` takes what the table leaves, never below `minWidth`.
        var width: CGFloat?
        var minWidth: CGFloat = 0
    }

    struct Cell: Equatable {
        var text: String
        var style: SectionGridText.Style = .secondary
        var isMonospaced = false
    }

    struct Item: Equatable, Identifiable {
        let id: String
        /// One per column, in column order.
        var cells: [Cell]
        /// What VoiceOver says for the whole row.
        var spoken: String
    }

    var columns: [Column]
    var items: [Item]
    var emptyMessage: String

    /// The columns' widths in a table whose own columns are `tableWidth` wide, after the `indent`: fixed columns keep
    /// theirs, the flexible ones share the rest equally, each at least its minimum.
    static func widths(_ columns: [Column], tableWidth: CGFloat, indent: CGFloat) -> [CGFloat] {
        let fixed = columns.compactMap(\.width).reduce(0, +)
        let flexible = columns.count { $0.width == nil }
        let share = flexible == 0 ? 0 : max(0, tableWidth - indent - fixed) / CGFloat(flexible)
        return columns.map { $0.width ?? max($0.minWidth, share) }
    }
}

// MARK: - Nested rows

/// The cells of one nested line: `cells` laid out on `widths`, the first one after the chevron gutter, in the row
/// chrome of the table (insets, separator, the accent selection).
private struct SectionGridDetailCells<Cell: View>: View {
    let widths: [CGFloat]
    var isSelected = false
    @ViewBuilder let cell: (Int) -> Cell

    var body: some View {
        HStack(spacing: 0) {
            ForEach(widths.indices, id: \.self) { index in
                cell(index)
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .frame(width: widths[index], height: DesignTokens.Metrics.TableLook.rowHeight, alignment: .leading)
                    .clipped()
                    .padding(.leading, index == 0 ? DesignTokens.Metrics.SectionGridLook.disclosureWidth : 0)
                    .dataGridCellChrome(
                        isFirst: index == 0, isLast: index == widths.count - 1, isSelected: isSelected
                    )
            }
        }
        .environment(\.sectionGridRowIsSelected, isSelected)
    }
}

/// The nested table's title line: the column titles in `textTertiary`, no menu, no sort.
struct SectionGridDetailHeaderRow: View, @MainActor Equatable {
    let columns: [SectionGridDetail.Column]
    let widths: [CGFloat]

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        SectionGridDetailCells(widths: widths) { index in
            Text(columns[index].title)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
        }
        .accessibilityHidden(true)
    }
}

/// One nested row: a keyboard stop with the table's selection fill; a click selects it (and opens it where the
/// table's activation says), ↩ opens it.
struct SectionGridDetailRow<Row: Identifiable & Equatable>: View, @MainActor Equatable {
    let parent: Row.ID
    let item: SectionGridDetail.Item
    let widths: [CGFloat]
    let isSelected: Bool
    let actions: SectionGridActions<Row>

    static func == (lhs: SectionGridDetailRow, rhs: SectionGridDetailRow) -> Bool {
        lhs.parent == rhs.parent && lhs.item == rhs.item && lhs.widths == rhs.widths
            && lhs.isSelected == rhs.isSelected && lhs.actions === rhs.actions
    }

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        SectionGridDetailCells(widths: widths, isSelected: isSelected) { index in
            if item.cells.indices.contains(index) {
                let cell = item.cells[index]
                SectionGridText(cell.text, style: cell.style, isMonospaced: cell.isMonospaced)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { [actions, parent, id = item.id] in actions.click(.detail(parent, id)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.spoken)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { [actions, parent, id = item.id] in actions.openDetail(parent, id) }
    }
}

/// The line an open row with no nested row shows instead of a table.
struct SectionGridDetailEmptyRow: View, @MainActor Equatable {
    let message: String
    let width: CGFloat

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        SectionGridDetailCells(widths: [width]) { _ in
            SectionGridText(message, style: .tertiary)
        }
    }
}
