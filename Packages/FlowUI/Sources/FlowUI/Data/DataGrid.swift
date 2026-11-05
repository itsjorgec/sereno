// DataGrid — the Data tab's grid (DESIGN §10; mockup 04 `table.dgrid`): sticky header, click / ⇧-click sort with
// order badges, resizable columns, frozen `id`, monospace for id/timestamps/JSON, JSON cells collapsed to one line
// with in-place expand and Copy JSON, multi-row selection, double-click/↩ opens the row detail.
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
    @State private var hoveredRow: Int?

    var body: some View {
        let content = model.content
        TopLeadingScrollView(onHorizontalScroll: { scrollX = $0 }, content: {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(content.values.indices, id: \.self) { index in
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

    // MARK: Header

    private func header(_ content: GridContent) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(content.columns.enumerated()), id: \.element.id) { index, column in
                DataGridHeaderCell(
                    column: column,
                    width: width(column),
                    badge: model.isQueryMode ? nil : model.grid.badge(for: column.name),
                    isFrozen: isFrozen(column, at: index),
                    onSort: { additive in Task { await model.toggleSort(column.name, additive: additive) } },
                    onResize: { model.grid.resize(column.name, to: $0) },
                    onResetWidth: { model.grid.widths[column.name] = nil }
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
        return HStack(spacing: 0) {
            ForEach(Array(content.columns.enumerated()), id: \.element.id) { columnIndex, column in
                let key = "\(rowID.map(String.init) ?? "q\(index)"):\(column.name)"
                DataGridCell(
                    value: values.indices.contains(columnIndex) ? values[columnIndex] : .null,
                    column: column,
                    density: model.grid.density,
                    isExpanded: model.expandedCells.contains(key),
                    showsCopy: hoveredRow == index,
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
                .background(isFrozen(column, at: columnIndex) ? DesignTokens.Colors.surface : .clear)
                .background(alignment: .trailing) {
                    (isFrozen(column, at: columnIndex) ? DesignTokens.Colors.borderStrong : DesignTokens.Colors.border)
                        .frame(width: 1)
                }
                .overlay { rowFill(isSelected: isSelected, index: index).allowsHitTesting(false) }
                .offset(x: isFrozen(column, at: columnIndex) ? scrollX : 0)
                .zIndex(isFrozen(column, at: columnIndex) ? 1 : 0)
            }
        }
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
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
    private func rowFill(isSelected: Bool, index: Int) -> some View {
        if isSelected {
            AccentSoftFill()
        } else if hoveredRow == index {
            DesignTokens.Colors.surfaceHover
        }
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

/// A header cell: name, type tag, sort arrow and order badge; click sorts, ⇧-click adds a secondary key; the
/// trailing 6 pt strip resizes (D-28 look), double-click resets.
struct DataGridHeaderCell: View {
    let column: GridColumn
    let width: CGFloat
    let badge: SortBadge?
    let isFrozen: Bool
    var onSort: (Bool) -> Void
    var onResize: (CGFloat) -> Void
    var onResetWidth: () -> Void
    @State private var dragStart: CGFloat?
    @State private var hoveringGrip = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if column.isNumeric {
                Spacer(minLength: 0)
            }
            Text(column.name)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(column.typeTag.uppercased())
                .font(DesignTokens.Typography.ui(DataMetrics.badgeSize))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize()
            if let badge {
                Image(systemName: badge.ascending ? "arrow.up" : "arrow.down")
                    .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.accent)
                if let order = badge.order {
                    Text("\(order)")
                        .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.accent)
                        .padding(.horizontal, 3)
                        .background(
                            DesignTokens.Colors.accentSoft(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                        )
                }
            }
            if !column.isNumeric {
                Spacer(minLength: 0)
            }
        }
        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
        .foregroundStyle(badge == nil ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(width: width, height: DataMetrics.headerHeight)
        .background(DesignTokens.Colors.surface)
        .contentShape(Rectangle())
        .onClick { onSort($0.shift) }
        .overlay(alignment: .trailing) { grip }
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(column.name)
        .accessibilityValue(badge.map { $0.ascending ? "sorted ascending" : "sorted descending" } ?? "")
        .accessibilityHint("Click to sort, Shift-click to add a secondary sort")
        .accessibilityAddTraits(.isHeader)
    }

    private var grip: some View {
        Rectangle()
            .fill(hoveringGrip || dragStart != nil ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .overlay(alignment: .trailing) {
                (isFrozen ? DesignTokens.Colors.borderStrong : DesignTokens.Colors.border).frame(width: 1)
            }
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

/// One cell: text per type, `NULL` muted, JSON collapsed to one line with a disclosure and Copy JSON.
struct DataGridCell: View {
    let value: JSONValue
    let column: GridColumn
    let density: DataDensity
    let isExpanded: Bool
    let showsCopy: Bool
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
                    .foregroundStyle(value.isNull ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(truncation)
                    .frame(maxWidth: .infinity, alignment: column.isNumeric ? .trailing : .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .padding(.vertical, density.verticalPadding)
    }

    private var isJSON: Bool {
        switch value {
        case .array, .object: true
        default: column.type == .json && !value.isNull
        }
    }

    private var font: Font {
        column.isMonospaced ? DesignTokens.Typography.mono(DataMetrics.monoSize) : DesignTokens.Typography.body
    }

    private var jsonCell: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sp1) {
            Button(action: onToggleExpand) {
                Image(systemName: "chevron.right")
                    .font(DesignTokens.Typography.ui(DataMetrics.badgeSize, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: DesignTokens.Spacing.sp4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Collapse JSON" : "Expand JSON")
            if isExpanded {
                ScrollView([.vertical, .horizontal]) {
                    Text(JSONPretty.string(value))
                        .font(DesignTokens.Typography.mono(DataMetrics.monoSize))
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
                    .font(DesignTokens.Typography.mono(DataMetrics.monoSize))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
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
