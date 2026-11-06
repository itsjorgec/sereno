// TableFilterBar — the shared Filter button, the `column · operator · value` chip and the "Where" row of chips
// (DESIGN §10, D-103; mockup 04 `.fchip`). The Data table and every section table use them: the button opens
// `TableFilterEditor` to add a filter, a click on a chip opens the same popover on that filter (or, where the table
// has header menus, that column's header menu, D-106: the table decides in `onEdit`), × removes one and "Clear" removes
// them all. The row shows only while a filter is set. A list filter's chip reads "Room is any of Kitchen, Den +2".

import FlowStore
import SwiftUI

/// Whether the Filter popover is up, and on which chip (`nil` adds a new filter). The section's view holds it, so
/// the button and the chips under the bar open one popover.
struct TableFilterPresentation: Equatable {
    var isPresented = false
    var editing: RowFilter?

    mutating func add() {
        editing = nil
        isPresented = true
    }

    mutating func edit(_ filter: RowFilter) {
        editing = filter
        isPresented = true
    }
}

/// The toolbar's "Filter" button; the editor pops over it.
struct TableFilterButton: View {
    let columns: [TableFilterColumn]
    @Binding var presentation: TableFilterPresentation
    var defaultColumn: String?
    var refusesInvalidValues = false
    /// The value lists for "is any of" / "is none of" (D-106); without one the editor does not offer them.
    var values: ((TableValueQuery) async -> TableValueList)?
    /// The table's filters, so a value list shows only what the other filters leave.
    var tableFilters: [RowFilter] = []
    var onApply: (RowFilter) -> Void

    var body: some View {
        SecondaryButton("Filter", systemImage: "line.3.horizontal.decrease") {
            presentation.add()
        }
        .popover(isPresented: $presentation.isPresented) {
            TableFilterEditor(
                columns: columns, filter: presentation.editing, defaultColumn: defaultColumn,
                refusesInvalidValues: refusesInvalidValues, values: values, tableFilters: tableFilters
            ) { filter in
                presentation.isPresented = false
                onApply(filter)
            }
        }
    }
}

/// What one chip reads.
struct TableFilterChipLabel: Hashable {
    /// The column as named on the chip.
    var column: String
    /// Product words for the value ("Dining Lights"); `nil` shows the filter's own value(s).
    var value: String?
    /// The column is an identifier (a Data grid column): monospace, and a raw value too.
    var isIdentifier: Bool
    /// The column's type, for the words of a value list ("6 Nov" for a day); `nil` shows keys as written.
    var type: ColumnType?

    /// The chip for `filter` on one of `columns`; an unknown column shows the filter's own column text.
    init(_ filter: RowFilter, columns: [TableFilterColumn]) {
        let column = columns.first { $0.id == filter.column }
        self.init(
            column: column?.title ?? filter.column, isIdentifier: column?.isIdentifier ?? false, type: column?.type
        )
    }

    init(column: String, value: String? = nil, isIdentifier: Bool, type: ColumnType? = nil) {
        self.column = column
        self.value = value
        self.isIdentifier = isIdentifier
        self.type = type
    }

    /// What the chip shows after the operator for `filter` (D-106): the value, both ends of "between", the days of
    /// "on" ("1 Nov – 6 Nov", "6 Nov", "1 Nov or later", "6 Nov or earlier"), or the first two entries of a value list
    /// and how many more ("Kitchen, Den +2").
    func valueText(for filter: RowFilter) -> String {
        if let value {
            return value
        }
        if filter.op.takesValueList {
            let names = filter.values.map { TableValueLabel.short($0, type: type ?? .text) }
            let more = names.count > 2 ? " +\(names.count - 2)" : ""
            return names.prefix(2).joined(separator: ", ") + more
        }
        if filter.op == .onDays {
            return Self.days(filter)
        }
        if type == .datetime, let words = Self.boundDays(filter) {
            return words
        }
        return filter.op.valueCount == 2 ? "\(filter.value) – \(filter.secondValue)" : filter.value
    }

    /// The days of an "on" filter in words.
    static func days(_ filter: RowFilter) -> String {
        guard let bounds = try? RowListSQL.dayBounds(filter, column: filter.column) else {
            return "\(filter.value) – \(filter.secondValue)"
        }
        let day = { (key: String) in TableValueLabel.short(key, type: .datetime) }
        switch (bounds.from, bounds.to) {
        case let (from?, to?) where from == to: return day(from)
        case let (from?, to?): return "\(day(from)) – \(day(to))"
        case let (from?, nil): return "\(day(from)) or later"
        case let (nil, to?): return "\(day(to)) or earlier"
        case (nil, nil): return ""
        }
    }

    /// "before" / "after" / "between" whose values are all bare dates (local days), in words: "6 Nov", "1 Nov and
    /// 6 Nov" (earlier first); `nil` for any other filter, so a timestamp keeps the value as written.
    static func boundDays(_ filter: RowFilter) -> String? {
        guard TableDayInput.takesBounds(filter.op, type: .datetime) else { return nil }
        let keys = [filter.value, filter.secondValue].prefix(filter.op.valueCount)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard keys.allSatisfy(RowListSQL.isDayKey) else { return nil }
        return keys.sorted().map { TableValueLabel.short($0, type: .datetime) }.joined(separator: " and ")
    }

    /// The whole filter in words, for VoiceOver and the tooltip (every entry of a list).
    func spokenValue(for filter: RowFilter) -> String {
        guard value == nil, filter.op.takesValueList else { return valueText(for: filter) }
        return filter.values.map { TableValueLabel.full($0, type: type ?? .text) }.joined(separator: ", ")
    }

    /// Whether the chip shows a value at all ("Time today" has none).
    func showsValue(for filter: RowFilter) -> Bool {
        value != nil || filter.op.valueCount > 0 || filter.op.takesValueList
    }
}

/// One `column · operator · value` chip.
struct TableFilterChip: View {
    let filter: RowFilter
    let label: TableFilterChipLabel
    var onEdit: () -> Void
    var onRemove: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Button(action: onEdit) {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(label.column).font(label.isIdentifier ? Self.mono : Self.words)
                    Text(filter.op.label).font(DesignTokens.Typography.subtitle).opacity(0.7)
                    if label.showsValue(for: filter) {
                        Text(valueText)
                            .font(label.value == nil && label.isIdentifier && !filter.op.takesValueList
                                ? Self.mono : Self.words)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .buttonStyle(.plain)
            .help("\(label.column) \(filter.op.label) \(label.spokenValue(for: filter))")
            .accessibilityLabel("Edit filter \(label.column) \(filter.op.label) \(label.spokenValue(for: filter))")
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove filter on \(label.column)")
        }
        .foregroundStyle(DesignTokens.Colors.accent)
        .padding(.leading, DesignTokens.Spacing.sp2)
        .padding(.trailing, DesignTokens.Spacing.sp1)
        .frame(minHeight: ControlDensity.dense.height)
        .background(DesignTokens.Colors.accentSoft(for: colorScheme), in: Capsule())
    }

    private static var mono: Font {
        DesignTokens.Typography.mono(DesignTokens.Typography.fsSM)
    }

    private static var words: Font {
        DesignTokens.Typography.subtitle
    }

    private var valueText: String {
        label.valueText(for: filter)
    }
}

/// The "Where" row under a toolbar: the chips, then "Clear". Show it only while `filters` is not empty.
struct TableFilterBar: View {
    let filters: [RowFilter]
    var label: (RowFilter) -> TableFilterChipLabel
    var onEdit: (RowFilter) -> Void
    var onRemove: (RowFilter) -> Void
    var onClear: () -> Void

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            Text("Where")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            ChipRow {
                ForEach(filters) { filter in
                    TableFilterChip(filter: filter, label: label(filter)) {
                        onEdit(filter)
                    } onRemove: {
                        onRemove(filter)
                    }
                }
            }
            Spacer(minLength: 0)
            TextButton("Clear", action: onClear)
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.vertical, DesignTokens.Spacing.sp1)
        .background(DesignTokens.Colors.surfaceSunken)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
    }
}

/// A section table's filter state wired to the shared controls: the button for the header's filter slot and the
/// "Where" row for under it, both over one `[RowFilter]` binding.
@MainActor
struct SectionTableFilters {
    let columns: [TableFilterColumn]
    @Binding var filters: [RowFilter]
    @Binding var presentation: TableFilterPresentation
    /// The table's value lists (D-106), usually `TableValueLister` over its rows; with one the Filter editor offers
    /// "is any of" / "is none of" with the checklist.
    var values: ((TableValueQuery) async -> TableValueList)?
    /// A chip click: reopen the column's header menu and return `true`, or `false` to edit in the Filter editor.
    var reopen: ((RowFilter) -> Bool)?

    var button: some View {
        TableFilterButton(
            columns: columns, presentation: $presentation, refusesInvalidValues: true, values: values,
            tableFilters: filters
        ) { filter in
            filters.upsert(filter)
        }
    }

    @ViewBuilder
    var bar: some View {
        if !filters.isEmpty {
            TableFilterBar(
                filters: filters,
                label: { TableFilterChipLabel($0, columns: columns) },
                onEdit: { filter in
                    if reopen?(filter) != true {
                        presentation.edit(filter)
                    }
                },
                onRemove: { filters.remove(id: $0.id) },
                onClear: { filters.removeAll() }
            )
        }
    }
}

#Preview("Filter bar") {
    @Previewable @State var filters = [
        RowFilter(column: "room", op: .equals, value: "Kitchen"),
        RowFilter(column: "seen", op: .last24Hours),
    ]
    @Previewable @State var presentation = TableFilterPresentation()
    let columns = [
        TableFilterColumn(id: "room", title: "Room", type: .text),
        TableFilterColumn(id: "seen", title: "Last seen", type: .datetime),
    ]
    let controls = SectionTableFilters(columns: columns, filters: $filters, presentation: $presentation)
    ControlPreviewPair {
        VStack(spacing: 0) {
            controls.button
            controls.bar
        }
    }
}
