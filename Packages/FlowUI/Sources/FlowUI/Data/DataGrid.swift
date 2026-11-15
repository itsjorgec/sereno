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
// Keeping it cheap (2026-11-06, `DataGridInvalidationTests`): each row is an `Equatable` `DataGridRow` identified by
// its table `id`, so a selection, a reload or a live row redraws only the rows that changed; the horizontal scroll
// and the hovered row live in `DataGridLiveState`, read only by the frozen cells and the two rows a hover moves
// between. Nothing that changes per frame may be read in this view's body.
//
// Header menus (D-106): each header cell carries a `TableHeaderMenuButton` in its trailing slot (`DataGridHeaderMenu`),
// shown while the pointer is over the header (`DataGridHeaderHover`, one flag per column), while its menu is open and
// while the column is filtered. The rest of the header still sorts on a click. The menu itself is drawn by the table
// view's `tableHeaderMenuHost`, outside this scroll view; which menu is open is read only by the header buttons and
// the host, never by the grid or its rows. In query mode the menu only sorts the result (a result has no filters).
//
// The scroll view pins its content top-leading (UI pass 2026-11-04): a plain `ScrollView` centred a page shorter
// than the pane, leaving a blank band above the header. It is rebuilt per table and per mode, so a new table never
// opens at the previous one's scroll offset with columns already slid under the frozen `id`.

import FlowEngine
import FlowStore
import SwiftUI

struct DataGrid: View {
    @Bindable var model: DataModel
    /// The horizontal scroll and the hovered row live outside this view's state (`DataGridLiveState`): a change
    /// redraws the frozen cells or the two rows involved, never the whole grid.
    @State private var scroll: DataGridScrollX
    @State private var hover: DataGridHover
    /// The header cell under the pointer; read only by the header menu buttons.
    @State private var headerHover: DataGridHeaderHover
    /// The query result's header sort; kept across runs while its column is in the result.
    @State private var resultSort: ResultSort?

    /// `scroll`, `hover` and `headerHover` are injectable for the invalidation tests; the app passes none.
    init(
        model: DataModel, scroll: DataGridScrollX = DataGridScrollX(), hover: DataGridHover = DataGridHover(),
        headerHover: DataGridHeaderHover = DataGridHeaderHover()
    ) {
        self.model = model
        _scroll = State(initialValue: scroll)
        _hover = State(initialValue: hover)
        _headerHover = State(initialValue: headerHover)
    }

    var body: some View {
        #if DEBUG
            let _ = DataGridProbe.grid() // swiftlint:disable:this redundant_discardable_let
        #endif
        let content = model.content
        let layout = DataGridColumnLayout.layout(content.columns, model: model)
        let hasJSON = content.values.contains { row in
            zip(row, content.columns).contains { DataGridCell.isJSON($0, in: $1) }
        }
        TopLeadingScrollView(onHorizontalScroll: { [scroll] in scroll.set($0) }, content: {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(slots(content)) { slot in
                        row(slot, content: content, layout: layout, hasJSON: hasJSON)
                    }
                    if content.values.isEmpty {
                        emptyRow(content)
                    }
                } header: {
                    header(content, layout: layout)
                }
            }
        })
        .id(scrollIdentity)
        .onChange(of: scrollIdentity) { scroll.set(0) }
        .background(DesignTokens.Colors.surface)
        .accessibilityLabel(model.isQueryMode ? "Query results" : "Table rows")
    }

    private var scrollIdentity: ScrollIdentity {
        ScrollIdentity(table: model.openTable, isQueryMode: model.isQueryMode)
    }

    /// Rows in display order, identified by table `id` (a query result by position): a page comes sorted from SQL;
    /// a query result is ordered here.
    private func slots(_ content: GridContent) -> [DataGridRowSlot] {
        guard model.isQueryMode else {
            return content.rowIDs.indices.map { index in
                DataGridRowSlot(id: content.rowIDs[index].map(DataGridRowKey.row) ?? .result(index), index: index)
            }
        }
        return DataGridResultSort.order(content.values, columns: content.columns.map(\.name), by: resultSort)
            .map { DataGridRowSlot(id: .result($0), index: $0) }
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

    /// The header menu's sort rows for `column`: none for JSON (the menu filters by key only).
    private func headerSort(for column: GridColumn) -> TableHeaderSort? {
        guard column.type != .json else { return nil }
        guard model.isQueryMode else { return model.grid.headerSort(for: column.name) }
        guard let resultSort, resultSort.column == column.name else { return TableHeaderSort.none }
        return resultSort.ascending ? .ascending : .descending
    }

    /// A header menu's sort row: a page sorts in SQL by that column alone, a result in memory.
    private func menuSort(_ column: GridColumn, ascending: Bool) {
        if model.isQueryMode {
            resultSort = ResultSort(column: column.name, ascending: ascending)
        } else {
            Task { await model.sort(by: column.name, ascending: ascending) }
        }
    }

    // MARK: Header

    private func header(_ content: GridContent, layout: [DataGridColumnLayout]) -> some View {
        #if DEBUG
            _ = DataGridProbe.header()
        #endif
        return HStack(spacing: 0) {
            ForEach(layout, id: \.column.id) { column in
                let cell = DataGridHeaderCell(
                    column: column.column,
                    width: column.width,
                    badge: badge(for: column.column),
                    allowsSecondarySort: !model.isQueryMode,
                    accessory: DataGridHeaderMenu(
                        column: column.column, model: model, flag: headerHover.flag(column.column.name),
                        sort: headerSort(for: column.column),
                        onSort: { menuSort(column.column, ascending: $0) }
                    ),
                    onHover: { [headerHover] in headerHover.pointer($0, over: column.column.name) },
                    onSort: { additive in sort(column.column, additive: additive) },
                    onResize: { model.grid.resize(column.column.name, to: $0) },
                    onResetWidth: { model.grid.widths[column.column.name] = nil }
                )
                if column.isFrozen {
                    DataGridFrozenSlot(
                        scroll: scroll, isFirst: column.isFirst, isLast: column.isLast, showsSeparator: false,
                        content: cell
                    )
                    .zIndex(1)
                } else {
                    cell.dataGridCellChrome(isFirst: column.isFirst, isLast: column.isLast, showsSeparator: false)
                }
            }
        }
        .background(DesignTokens.Colors.surface)
    }

    // MARK: Rows

    private func row(
        _ slot: DataGridRowSlot, content: GridContent, layout: [DataGridColumnLayout], hasJSON: Bool
    ) -> DataGridRow {
        let rowID = content.rowIDs[slot.index]
        let expanded = model.expandedCells.isEmpty ? [] : Set(layout.compactMap { column in
            model.expandedCells.contains(slot.id.expansionKey(column.column.name)) ? column.column.name : nil
        })
        return DataGridRow(
            key: slot.id,
            rowID: rowID,
            values: content.values[slot.index],
            columns: layout,
            isSelected: rowID.map(model.selection.contains) ?? false,
            expanded: expanded,
            density: model.grid.density,
            model: model,
            scroll: scroll,
            hover: hover,
            hot: hasJSON ? hover.flag(slot.id) : nil
        )
    }

    private func emptyRow(_ content: GridContent) -> some View {
        let total = content.columns.reduce(0) { $0 + model.grid.width(of: $1) }
        let message = model.isQueryMode
            ? (model.queryResult == nil ? "Run a query (⌘↩) to see results." : "The query returned no rows.")
            : (model.grid.query.isUnfiltered
                ? (model.isBuiltIn ? BuiltInTable.emptyText(of: model.openTable) : "This table has no rows yet.") :
                "No rows match the filters.")
        return DataGridScrollFollower(
            scroll: scroll,
            content: Text(message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: max(total, DesignTokens.Metrics.sheetWidth))
                .padding(.vertical, DesignTokens.Spacing.sp6)
        )
    }
}

/// The grid's scroll view identity: a new table or a mode switch starts at the top-leading corner.
private struct ScrollIdentity: Hashable {
    let table: String?
    let isQueryMode: Bool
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
    /// The header menu button at the trailing edge (D-106); `nil` draws none (the table panel).
    var accessory: DataGridHeaderMenu?
    /// The pointer entered or left the cell (the menu button shows while it is over it).
    var onHover: (Bool) -> Void = { _ in }
    var onSort: (Bool) -> Void
    var onResize: (CGFloat) -> Void
    var onResetWidth: () -> Void
    @State private var dragStart: CGFloat?
    @State private var hoveringGrip = false
    @Environment(\.colorScheme) private var colorScheme

    private typealias Look = DesignTokens.Metrics.TableLook

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            sortArea
            if let accessory {
                accessory
            }
        }
        .padding(.leading, DesignTokens.Spacing.sp2 + Look.headerTitleOffset)
        .padding(.trailing, DesignTokens.Spacing.sp2)
        .frame(width: width, height: Look.headerHeight)
        .background(DesignTokens.Colors.surface)
        .onHover(perform: onHover)
        .tableHeaderColumnAnchor()
        .overlay(alignment: .trailing) { grip }
        .accessibilityElement(children: .contain)
    }

    /// Everything but the menu button: a click here sorts (the button takes its own clicks).
    private var sortArea: some View {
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
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onClick { onSort(allowsSecondarySort && $0.shift) }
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

/// A Data grid column's header menu button (D-106): reads its own hover flag, so a hover redraws only the buttons of
/// the two headers involved.
struct DataGridHeaderMenu: View {
    let column: GridColumn
    let model: DataModel
    let flag: DataGridHotFlag
    let sort: TableHeaderSort?
    let onSort: (Bool) -> Void

    var body: some View {
        let name = column.name
        TableHeaderMenuButton(
            column: TableFilterColumn(column),
            isHeaderHovered: flag.isHot,
            sort: sort,
            filters: model.isQueryMode ? [] : model.grid.filters,
            values: { [model] in await model.valueList($0) },
            onSort: onSort,
            onApply: { [model] filters in Task { await model.replaceFilters(on: name, with: filters) } },
            canFilter: !model.isQueryMode
        )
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
        #if DEBUG
            let _ = DataGridProbe.cell() // swiftlint:disable:this redundant_discardable_let
        #endif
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
        Self.isJSON(value, in: column)
    }

    /// A JSON cell (collapsed with a disclosure and Copy JSON) rather than a line of text.
    static func isJSON(_ value: JSONValue, in column: GridColumn) -> Bool {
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
            CopyButton("Copy JSON") { CopyJSON.copyToPasteboard(CopyJSON.prettyString(value)) }
                .opacity(showsCopy || isExpanded ? 1 : 0)
        }
    }
}

#Preview("Grid, few rows in a tall pane") {
    // `door_events` has 12 rows: the header must sit right under the toolbar, not centred in the pane.
    DataPreviewHost(openTable: "door_events")
}
