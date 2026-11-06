// TableFilterBar — the shared Filter button, the `column · operator · value` chip and the "Where" row of chips
// (DESIGN §10, D-103; mockup 04 `.fchip`). The Data table and every section table use them: the button opens
// `TableFilterEditor` to add a filter, a click on a chip opens the same popover on that filter, × removes one and
// "Clear" removes them all. The row shows only while a filter is set.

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
    var onApply: (RowFilter) -> Void

    var body: some View {
        SecondaryButton("Filter", systemImage: "line.3.horizontal.decrease") {
            presentation.add()
        }
        .popover(isPresented: $presentation.isPresented) {
            TableFilterEditor(
                columns: columns, filter: presentation.editing, defaultColumn: defaultColumn,
                refusesInvalidValues: refusesInvalidValues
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

    /// The chip for `filter` on one of `columns`; an unknown column shows the filter's own column text.
    init(_ filter: RowFilter, columns: [TableFilterColumn]) {
        let column = columns.first { $0.id == filter.column }
        self.init(column: column?.title ?? filter.column, isIdentifier: column?.isIdentifier ?? false)
    }

    init(column: String, value: String? = nil, isIdentifier: Bool) {
        self.column = column
        self.value = value
        self.isIdentifier = isIdentifier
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
                    if filter.op.valueCount > 0 {
                        Text(valueText)
                            .font(label.value == nil && label.isIdentifier ? Self.mono : Self.words)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit filter \(label.column) \(filter.op.label) \(valueText)")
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
        if let value = label.value {
            return value
        }
        return filter.op.valueCount == 2 ? "\(filter.value) – \(filter.secondValue)" : filter.value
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

    var button: some View {
        TableFilterButton(columns: columns, presentation: $presentation, refusesInvalidValues: true) { filter in
            filters.upsert(filter)
        }
    }

    @ViewBuilder
    var bar: some View {
        if !filters.isEmpty {
            TableFilterBar(
                filters: filters,
                label: { TableFilterChipLabel($0, columns: columns) },
                onEdit: { presentation.edit($0) },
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
