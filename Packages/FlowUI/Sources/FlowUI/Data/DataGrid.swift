// DataGrid — the Data tab's grid (DESIGN §10; mockup 04 `table.dgrid`): sticky header, click / ⇧-click sort with
// order badges, resizable columns, frozen `id`, JSON cells in monospace collapsed to one line with in-place expand
// and Copy JSON, multi-row selection, double-click/↩ opens the row detail. A query result sorts in memory on a
// header click (`DataGridResultSort`), one key, since there is no query to re-run per click.
//
// It looks like the system `Table` the Devices section shows (D-102): an unfilled header of small semibold accent
// titles with a chevron after the sorted one, 28 pt rows of body text (first column primary, the rest secondary),
// light separators inset to the first column's text, no column lines, no hover fill, an accent selection with
// rounded ends (`DataGridLook`). Tokens: `DesignTokens.Metrics.TableLook`.
//
// Why a custom grid and not SwiftUI `Table`: on Catalyst `Table` cannot freeze a column, draw custom header
// content (type tag, sort-order badges), take ⇧-click as a secondary sort, or grow a row for an expanded JSON cell.
// A two-axis `TopLeadingScrollView` over a `LazyVStack` with a pinned section header gives the sticky header; the
// frozen `id` column is offset by the horizontal scroll position, so it stays at the leading edge while the rest
// scrolls under it. Rows are lazy, so a 500-row page only builds what is on screen.
//
// The scroll view pins its content top-leading (UI pass 2026-11-04): a plain `ScrollView` centred a page shorter
// than the pane, leaving a blank band above the header. It is rebuilt per table and per mode, so a new table never
// opens at the previous one's scroll offset with columns already slid under the frozen `id`.

import FlowEngine
import FlowStore
import SwiftUI

struct DataGrid: View {
    @Bindable var model: DataModel
    @State private var scrollX: CGFloat = 0
    /// Only shows a JSON cell's Copy button; the system table has no hover fill.
    @State private var hoveredRow: Int?
    /// The query result's header sort; kept across runs while its column is in the result.
    @State private var resultSort: ResultSort?

    var body: some View {
        let content = model.content
        TopLeadingScrollView(onHorizontalScroll: { scrollX = $0 }, content: {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(displayOrder(content), id: \.self) { index in
                        row(index, content: content)
                    }
                    if content.values.isEmpty {
                        emptyRow(content)
                    }
                } header: {
                    header(content)
                }
            }
        })
        .id(scrollIdentity)
        .onChange(of: scrollIdentity) { scrollX = 0 }
        .background(DesignTokens.Colors.surface)
        .accessibilityLabel(model.isQueryMode ? "Query results" : "Table rows")
    }

    private var scrollIdentity: ScrollIdentity {
        ScrollIdentity(table: model.openTable, isQueryMode: model.isQueryMode)
    }

    private func width(_ column: GridColumn) -> CGFloat {
        model.grid.width(of: column)
    }

    private func isFrozen(_ column: GridColumn, at index: Int) -> Bool {
        index == 0 && !model.isQueryMode && model.grid.isFrozen(column)
    }

    /// Row indices in display order: a page comes sorted from SQL; a query result is ordered here.
    private func displayOrder(_ content: GridContent) -> [Int] {
        guard model.isQueryMode else { return Array(content.values.indices) }
        return DataGridResultSort.order(content.values, columns: content.columns.map(\.name), by: resultSort)
    }

    private func sort(_ column: GridColumn, additive: Bool) {
        if model.isQueryMode {
            resultSort = ResultSort.toggled(resultSort, column: column.name)
        } else {
            Task { await model.toggleSort(column.name, additive: additive) }
        }
    }

    private func badge(for column: GridColumn) -> SortBadge? {
        model.isQueryMode ? resultSort?.badge(for: column.name) : model.grid.badge(for: column.name)
    }

    // MARK: Header

    private func header(_ content: GridContent) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(content.columns.enumerated()), id: \.element.id) { index, column in
                DataGridHeaderCell(
                    column: column,
                    width: width(column),
                    badge: badge(for: column),
                    allowsSecondarySort: !model.isQueryMode,
                    onSort: { additive in sort(column, additive: additive) },
                    onResize: { model.grid.resize(column.name, to: $0) },
                    onResetWidth: { model.grid.widths[column.name] = nil }
                )
                .dataGridCellChrome(
                    isFirst: index == 0, isLast: index == content.columns.count - 1,
                    isFrozen: isFrozen(column, at: index), showsFrozenEdge: scrollX > 0, showsSeparator: false
                )
                .offset(x: isFrozen(column, at: index) ? scrollX : 0)
                .zIndex(isFrozen(column, at: index) ? 1 : 0)
            }
        }
        .background(DesignTokens.Colors.surface)
    }

    // MARK: Rows

    private func row(_ index: Int, content: GridContent) -> some View {
        let rowID = content.rowIDs[index]
        let isSelected = rowID.map(model.selection.contains) ?? false
        let values = content.values[index]
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(content.columns.enumerated()), id: \.element.id) { columnIndex, column in
                let key = "\(rowID.map(String.init) ?? "q\(index)"):\(column.name)"
                DataGridCell(
                    value: values.indices.contains(columnIndex) ? values[columnIndex] : .null,
                    column: column,
                    density: model.grid.density,
                    isExpanded: model.expandedCells.contains(key),
                    showsCopy: hoveredRow == index,
                    isFirstColumn: columnIndex == 0,
                    isSelected: isSelected,
                    truncation: model.isBuiltIn && column.name == "device" ? .middle : .tail,
                    onToggleExpand: {
                        if model.expandedCells.contains(key) {
                            model.expandedCells.remove(key)
                        } else {
                            model.expandedCells.insert(key)
                        }
                    }
                )
                .frame(width: width(column), alignment: .topLeading)
                .dataGridCellChrome(
                    isFirst: columnIndex == 0, isLast: columnIndex == content.columns.count - 1,
                    isSelected: isSelected, isFrozen: isFrozen(column, at: columnIndex), showsFrozenEdge: scrollX > 0
                )
                .offset(x: isFrozen(column, at: columnIndex) ? scrollX : 0)
                .zIndex(isFrozen(column, at: columnIndex) ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                hoveredRow = index
            } else if hoveredRow == index {
                hoveredRow = nil
            }
        }
        .modifier(DataRowGestures(rowID: rowID, model: model))
        .contextMenu { rowMenu(rowID: rowID, values: values, columns: content.columns) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    @ViewBuilder
    private func rowMenu(rowID: Int64?, values: [JSONValue], columns: [GridColumn]) -> some View {
        let object = DataFormat.rowObject(columns: columns, values: values)
        if let rowID {
            Button("Open Row") { model.sheet = .rowDetail(rowID) }
        }
        Button("Copy JSON") { CopyJSON.copyToPasteboard(CopyJSON.prettyString(object)) }
        if let rowID, !model.isQueryMode {
            Button("Copy as CSV") {
                if !model.selection.contains(rowID) {
                    model.selection = [rowID]
                }
                if let csv = model.selectionCSV() {
                    CopyJSON.copyToPasteboard(csv)
                }
            }
            let keys = DataFormat.promotableKeys(
                in: [object["data"] ?? .null], existing: Set(model.columns.map(\.name))
            )
            if !keys.isEmpty, !model.isBuiltIn {
                Menu("Promote to Column") {
                    ForEach(keys, id: \.self) { key in
                        Button(key) { promote(key) }
                    }
                }
            }
            if !model.isBuiltIn {
                Divider()
                Button("Delete Rows…", role: .destructive) {
                    if !model.selection.contains(rowID) {
                        model.selection = [rowID]
                    }
                    model.sheet = .deleteRows
                }
            }
        }
    }

    private func promote(_ key: String) {
        let type = DataFormat.suggestedType(for: key, in: model.pageDataValues)
        Task {
            do {
                try await model.promote(key, type: type)
            } catch {
                model.errorMessage = "Could not promote “\(key)”: \(error)"
            }
        }
    }

    private func emptyRow(_ content: GridContent) -> some View {
        let total = content.columns.reduce(0) { $0 + width($1) }
        let message = model.isQueryMode
            ? (model.queryResult == nil ? "Run a query (⌘↩) to see results." : "The query returned no rows.")
            : (model.grid.query.isUnfiltered
                ? (model.isBuiltIn ? "No device events recorded yet." : "This table has no rows yet.") :
                "No rows match the filters.")
        return Text(message)
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .frame(width: max(total, DesignTokens.Metrics.sheetWidth))
            .padding(.vertical, DesignTokens.Spacing.sp6)
            .offset(x: scrollX)
    }
}

/// The grid's scroll view identity: a new table or a mode switch starts at the top-leading corner.
private struct ScrollIdentity: Hashable {
    let table: String?
    let isQueryMode: Bool
}

/// Click selects, ⌘-click toggles, ⇧-click extends; double-click opens the row detail.
private struct DataRowGestures: ViewModifier {
    let rowID: Int64?
    let model: DataModel

    func body(content: Content) -> some View {
        if let rowID {
            content
                .onClick { modifiers in
                    model.select(rowID, toggle: modifiers.command, extend: modifiers.shift)
                }
                .onClick(count: 2) { _ in model.sheet = .rowDetail(rowID) }
        } else {
            content
        }
    }
}

/// A header cell as the system table draws one (D-102): the name in small semibold accent, a chevron after it when
/// the column is a sort key (with the key's order number, quiet, when there are several), and the type tag quiet at
/// the far end. Click sorts, ⇧-click adds a secondary key (table pages only); the trailing 6 pt strip resizes
/// (D-28), shown only under the pointer, and a double-click on it resets the width.
struct DataGridHeaderCell: View {
    let column: GridColumn
    let width: CGFloat
    let badge: SortBadge?
    /// ⇧-click adds a secondary key (a table page); a result grid sorts by one key.
    var allowsSecondarySort = true
    var onSort: (Bool) -> Void
    var onResize: (CGFloat) -> Void
    var onResetWidth: () -> Void
    @State private var dragStart: CGFloat?
    @State private var hoveringGrip = false
    @Environment(\.colorScheme) private var colorScheme

    private typealias Look = DesignTokens.Metrics.TableLook

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if column.isNumeric {
                typeTag
                Spacer(minLength: 0)
            }
            title
            if !column.isNumeric {
                Spacer(minLength: 0)
                typeTag
            }
        }
        .padding(.leading, DesignTokens.Spacing.sp2 + Look.headerTitleOffset)
        .padding(.trailing, DesignTokens.Spacing.sp2)
        .frame(width: width, height: Look.headerHeight)
        .background(DesignTokens.Colors.surface)
        .contentShape(Rectangle())
        .onClick { onSort(allowsSecondarySort && $0.shift) }
        .overlay(alignment: .trailing) { grip }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(column.name)
        .accessibilityValue(badge.map { $0.ascending ? "sorted ascending" : "sorted descending" } ?? "")
        .accessibilityHint(allowsSecondarySort ? "Click to sort, Shift-click to add a secondary sort" : "Click to sort")
        .accessibilityAddTraits(.isHeader)
    }

    private var title: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Text(column.name)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.accent)
                .lineLimit(1)
                .truncationMode(.tail)
            if let badge {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: badge.ascending ? "chevron.up" : "chevron.down")
                        .font(DesignTokens.Typography.ui(Look.chevronSize, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.accent)
                    if let order = badge.order {
                        Text("\(order)")
                            .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .monospacedDigit()
                    }
                }
                .fixedSize()
            }
        }
    }

    private var typeTag: some View {
        Text(column.typeTag.uppercased())
            .font(DesignTokens.Typography.ui(DataMetrics.badgeSize))
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .fixedSize()
    }

    private var grip: some View {
        Rectangle()
            .fill(hoveringGrip || dragStart != nil ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .frame(width: DesignTokens.Metrics.resizeHandleHitSize)
            .contentShape(Rectangle())
            .onHover { hoveringGrip = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? width
                        dragStart = start
                        onResize(start + value.translation.width)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onTapGesture(count: 2, perform: onResetWidth)
            .accessibilityLabel("Resize \(column.name)")
    }
}

/// One cell as the system table draws one (D-102): body text, the first column primary and the rest secondary,
/// `NULL` tertiary, all on the accent in a selected row; tabular digits for ids, numbers and timestamps; JSON in
/// monospace collapsed to one line with a disclosure and Copy JSON. At least one row high, text centred in it.
struct DataGridCell: View {
    let value: JSONValue
    let column: GridColumn
    let density: DataDensity
    let isExpanded: Bool
    let showsCopy: Bool
    var isFirstColumn = false
    var isSelected = false
    /// Middle for a built-in's device name, so a long id keeps both ends (D-57).
    var truncation: Text.TruncationMode = .tail
    var onToggleExpand: () -> Void

    var body: some View {
        Group {
            if isJSON {
                jsonCell
            } else {
                Text(DataFormat.cellText(value))
                    .font(font)
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(truncation)
                    .frame(maxWidth: .infinity, alignment: column.isNumeric ? .trailing : .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, isExpanded ? DesignTokens.Spacing.sp1 : 0)
        .frame(minHeight: density.rowHeight, alignment: .leading)
    }

    private var isJSON: Bool {
        switch value {
        case .array, .object: true
        default: column.type == .json && !value.isNull
        }
    }

    private var font: Font {
        if column.isMonospaced {
            return DesignTokens.Typography.mono(DataMetrics.cellMonoSize)
        }
        return column.usesTabularDigits ? DesignTokens.Typography.body.monospacedDigit() : DesignTokens.Typography.body
    }

    private var textColor: Color {
        if isSelected {
            return DesignTokens.Colors.textOnAccent
        }
        if value.isNull {
            return DesignTokens.Colors.textTertiary
        }
        return isFirstColumn ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    private var jsonCell: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp1) {
            Button(action: onToggleExpand) {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                    .frame(width: DesignTokens.Spacing.sp4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse JSON" : "Expand JSON")
            if isExpanded {
                ScrollView([.vertical, .horizontal]) {
                    Text(JSONPretty.string(value))
                        .font(DesignTokens.Typography.mono(DataMetrics.cellMonoSize))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .textSelection(.enabled)
                        .padding(DesignTokens.Spacing.sp1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: DataMetrics.expandedJSONMaxHeight)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    DesignTokens.Colors.surfaceSunken,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                )
            } else {
                Text(DataFormat.cellText(value))
                    .font(DesignTokens.Typography.mono(DataMetrics.cellMonoSize))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            CopyJSONButton(value: value)
                .opacity(showsCopy || isExpanded ? 1 : 0)
        }
    }
}

#Preview("Grid, few rows in a tall pane") {
    // `door_events` has 12 rows: the header must sit right under the toolbar, not centred in the pane.
    DataPreviewHost(openTable: "door_events")
}
