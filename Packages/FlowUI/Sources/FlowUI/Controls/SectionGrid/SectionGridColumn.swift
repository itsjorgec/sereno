// SectionGridColumn — what a section table declares per column for `SectionGrid` (D-102, D-106): an id (the same
// string the model sorts by and D-103's `TableFilterColumn.id` uses), a title, min / ideal widths from tokens, an
// alignment, whether a header click sorts by it, whether it is hidden right now, and a cell builder over the row value.
// Also the sort value the header binds to, and how a row opens.

import SwiftUI

/// How a column's text sits in its cells and header.
enum SectionGridAlignment: Sendable, Hashable {
    /// Text from the leading edge.
    case leading
    /// Counts and sizes: trailing, tabular digits, header title trailing too.
    case numeric
}

/// The table's sort: one column id and a direction. The section's model owns it; the header's chevron follows it.
struct SectionGridSort: Sendable, Hashable {
    var column: String
    var ascending: Bool

    init(column: String, ascending: Bool = true) {
        self.column = column
        self.ascending = ascending
    }

    /// A header click on `column` (D-102): the sorted column reverses, any other column sorts ascending first.
    func toggled(by column: String) -> SectionGridSort {
        column == self.column ? SectionGridSort(column: column, ascending: !ascending)
            : SectionGridSort(column: column, ascending: true)
    }
}

/// What opens a row besides ↩ (which always opens the selected row).
enum SectionGridActivation: Sendable, Hashable {
    /// One click selects and opens (Devices: the row's page, D-85).
    case singleClick
    /// A click selects; a second click on the same row within the double-click interval opens it.
    case doubleClick
}

/// One column of a `SectionGrid`.
struct SectionGridColumn<Row>: Identifiable {
    let id: String
    let title: String
    let minWidth: CGFloat
    let idealWidth: CGFloat
    var alignment: SectionGridAlignment = .leading
    var isSortable = true
    /// A column the section drops for now (Devices drops Type below its narrow width, D-82); its width is kept.
    var isHidden = false
    let cell: @MainActor (Row) -> AnyView

    init(
        _ title: String,
        id: String,
        width: (min: CGFloat, ideal: CGFloat),
        alignment: SectionGridAlignment = .leading,
        isSortable: Bool = true,
        @ViewBuilder cell: @escaping @MainActor (Row) -> some View
    ) {
        self.id = id
        self.title = title
        minWidth = width.min
        idealWidth = max(width.min, width.ideal)
        self.alignment = alignment
        self.isSortable = isSortable
        self.cell = { AnyView(cell($0)) }
    }

    /// The same column, hidden while `hidden` is true.
    func hidden(_ hidden: Bool) -> SectionGridColumn {
        var copy = self
        copy.isHidden = hidden
        return copy
    }

    /// The width rule of this column, for `SectionGridWidths`.
    var widthSpec: SectionGridWidths.Spec {
        SectionGridWidths.Spec(id: id, min: minWidth, ideal: idealWidth)
    }
}

/// The trailing group that closes a table (Devices' "Other accessories", D-84): a header row with a disclosure,
/// collapsed or open, then its rows. It stays last whatever the sort; the section orders its rows.
struct SectionGridGroup<Row> {
    /// Spoken with the count and the state ("Other accessories, 3, collapsed").
    let title: String
    let count: Int
    let isExpanded: Binding<Bool>
    let rows: [Row]
    /// The header row's content per column id; the first column's content follows the disclosure chevron.
    let headerCell: @MainActor (String) -> AnyView

    init(
        title: String, count: Int, isExpanded: Binding<Bool>, rows: [Row],
        @ViewBuilder headerCell: @escaping @MainActor (_ columnID: String) -> some View
    ) {
        self.title = title
        self.count = count
        self.isExpanded = isExpanded
        self.rows = rows
        self.headerCell = { AnyView(headerCell($0)) }
    }
}

extension EnvironmentValues {
    /// Whether the row this cell is in is selected: cells switch to `textOnAccent` on the accent fill, as
    /// `DataGridCell` does.
    @Entry var sectionGridRowIsSelected: Bool = false
}

/// A plain text cell in the D-102 look: the first column primary, the rest secondary, everything `textOnAccent` in a
/// selected row; monospaced for names the user types; tabular digits in a numeric column.
struct SectionGridText: View {
    enum Style {
        case primary
        case secondary
        case tertiary
    }

    let text: String
    var style: Style = .secondary
    var isMonospaced = false
    var isNumeric = false
    @Environment(\.sectionGridRowIsSelected) private var isSelected

    init(_ text: String, style: Style = .secondary, isMonospaced: Bool = false, isNumeric: Bool = false) {
        self.text = text
        self.style = style
        self.isMonospaced = isMonospaced
        self.isNumeric = isNumeric
    }

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: isNumeric ? .trailing : .leading)
    }

    private var font: Font {
        if isMonospaced {
            return DesignTokens.Typography.mono(DesignTokens.Typography.fsMD)
        }
        return isNumeric ? DesignTokens.Typography.body.monospacedDigit() : DesignTokens.Typography.body
    }

    private var color: Color {
        if isSelected {
            return DesignTokens.Colors.textOnAccent
        }
        return switch style {
        case .primary: DesignTokens.Colors.textPrimary
        case .secondary: DesignTokens.Colors.textSecondary
        case .tertiary: DesignTokens.Colors.textTertiary
        }
    }
}
