// DataGridRow — one row of the Data grid as its own `Equatable` view (2026-11-06). Its inputs are plain values (the
// row's cells, the column layout, whether it is selected, which of its JSON cells are open, the density) plus
// references compared by identity, so when the grid's body runs again (a selection, a reload, a live row arriving)
// SwiftUI skips every row whose inputs did not change. A row never reads `DataModel` in its body: anything it reads
// there would tie every row to that property. The model is used in actions and in the row menu, which is its own view,
// attached per cell so it can lead with D-141's quick filter for that cell.
//
// Rows are identified by their table `id` (`DataGridRowKey`), not their position, so a live row arriving at the top of
// a Device events page builds that one row; the rows below keep their views.

import DeviceKit
import FlowEngine
import FlowStore
import SwiftUI

/// A row's identity in the grid: its table `id`, or its position in a query result (which has no ids).
enum DataGridRowKey: Hashable {
    case row(Int64)
    case result(Int)

    /// The prefix of the row's keys in `DataModel.expandedCells` (`rowKey:column`).
    var expansionPrefix: String {
        switch self {
        case let .row(id): "\(id)"
        case let .result(index): "q\(index)"
        }
    }

    func expansionKey(_ column: String) -> String {
        "\(expansionPrefix):\(column)"
    }
}

/// One column as every row of the grid lays it out; built once per grid evaluation.
struct DataGridColumnLayout: Equatable {
    let column: GridColumn
    let width: CGFloat
    let isFrozen: Bool
    let isFirst: Bool
    let isLast: Bool
    /// Middle truncation for a built-in's device name, so a long id keeps both ends (D-57).
    let truncatesMiddle: Bool
    /// The Device events grid's Capability, Value and Previous columns name a custom capability as the owner did
    /// (D-132); `nil` everywhere else, so other grids draw what is stored.
    var aliases: DataGridAliasColumn?

    /// The grid's columns in display order.
    @MainActor
    static func layout(_ columns: [GridColumn], model: DataModel) -> [DataGridColumnLayout] {
        let grid = model.grid
        let isQueryMode = model.isQueryMode
        let isBuiltIn = model.isBuiltIn
        let showsAliases = !isQueryMode && model.openTable == BuiltInTable.deviceEvents
            && !model.capabilityAliases.isEmpty
        return columns.enumerated().map { index, column in
            DataGridColumnLayout(
                column: column,
                width: grid.width(of: column),
                isFrozen: index == 0 && !isQueryMode && grid.isFrozen(column),
                isFirst: index == 0,
                isLast: index == columns.count - 1,
                truncatesMiddle: isBuiltIn && column.name == "device",
                aliases: showsAliases ? DataGridAliasColumn(column: column.name, table: model.capabilityAliases) : nil
            )
        }
    }
}

/// A Device events column that shows a custom capability's alias (D-132, ADR 0037 §4): the Capability cell reads the
/// alias name with the stored slug in its tooltip, Value and Previous read as the alias writes them. Display only:
/// the row's values, the row menu's copies, filters, value lists and SQL keep the slug and the raw value.
struct DataGridAliasColumn: Equatable {
    enum Role: Equatable {
        case capability
        case value
    }

    let role: Role
    let table: CapabilityAliasTable

    /// `nil` for a column that shows nothing of an alias.
    init?(column: String, table: CapabilityAliasTable) {
        switch column {
        case "capability": role = .capability
        case "value", "previous": role = .value
        default: return nil
        }
        self.table = table
    }

    /// The cell at `index` of a row: what it shows instead of the stored value, or `nil` to show it as stored.
    static func display(
        at index: Int, values: [JSONValue], columns: [DataGridColumnLayout]
    ) -> BuiltInTable.CellDisplay? {
        guard columns.indices.contains(index), let aliases = columns[index].aliases,
              let slugIndex = columns.firstIndex(where: { $0.column.name == "capability" }),
              values.indices.contains(slugIndex), values.indices.contains(index),
              let slug = values[slugIndex].stringValue
        else { return nil }
        return switch aliases.role {
        case .capability: BuiltInTable.capabilityDisplay(slug, aliases: aliases.table)
        case .value: BuiltInTable.valueDisplay(values[index], capability: slug, aliases: aliases.table)
        }
    }
}

/// A row's place in the grid's `ForEach`: its identity and where its values are in `GridContent`.
struct DataGridRowSlot: Identifiable {
    let id: DataGridRowKey
    let index: Int
}

struct DataGridRow: View, Equatable {
    let key: DataGridRowKey
    let rowID: Int64?
    let values: [JSONValue]
    let columns: [DataGridColumnLayout]
    let isSelected: Bool
    /// Names of this row's JSON cells that are open.
    let expanded: Set<String>
    let density: DataDensity
    let model: DataModel
    let scroll: DataGridScrollX
    let hover: DataGridHover
    /// The row's hover flag, only when a cell has a Copy JSON button to show; `nil` never redraws on hover.
    let hot: DataGridHotFlag?

    nonisolated static func == (lhs: DataGridRow, rhs: DataGridRow) -> Bool {
        lhs.key == rhs.key && lhs.rowID == rhs.rowID && lhs.isSelected == rhs.isSelected
            && lhs.density == rhs.density && lhs.expanded == rhs.expanded && lhs.model === rhs.model
            && lhs.scroll === rhs.scroll && lhs.hover === rhs.hover && lhs.hot === rhs.hot
            && lhs.columns == rhs.columns && lhs.values == rhs.values
    }

    var body: some View {
        #if DEBUG
            let _ = DataGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        let showsCopy = hot?.isHot ?? false
        HStack(alignment: .top, spacing: 0) {
            ForEach(columns.indices, id: \.self) { columnIndex in
                let layout = columns[columnIndex]
                let display = DataGridAliasColumn.display(at: columnIndex, values: values, columns: columns)
                let stored = values.indices.contains(columnIndex) ? values[columnIndex] : .null
                let value = display.map { JSONValue.string($0.text) } ?? stored
                let cell = DataGridCell(
                    value: value,
                    column: layout.column,
                    density: density,
                    isExpanded: expanded.contains(layout.column.name),
                    // Only a JSON cell shows Copy JSON; the others keep equal inputs and are skipped on hover.
                    showsCopy: showsCopy && DataGridCell.isJSON(value, in: layout.column),
                    isFirstColumn: layout.isFirst,
                    isSelected: isSelected,
                    truncation: layout.truncatesMiddle ? .middle : .tail,
                    onToggleExpand: { [model, key] in
                        let cellKey = key.expansionKey(layout.column.name)
                        if model.expandedCells.contains(cellKey) {
                            model.expandedCells.remove(cellKey)
                        } else {
                            model.expandedCells.insert(cellKey)
                        }
                    }
                )
                .frame(width: layout.width, alignment: .topLeading)
                // Per cell, so the menu knows its column and value (D-141); the menu is its own view.
                let menuCell = DataGridMenuCell(column: layout.column, value: stored, label: display?.text)
                if layout.isFrozen {
                    DataGridFrozenSlot(
                        scroll: scroll, isFirst: layout.isFirst, isLast: layout.isLast, isSelected: isSelected,
                        content: cell
                    )
                    .contextMenu { menu(menuCell) }
                    .zIndex(1)
                } else {
                    cell.dataGridCellChrome(isFirst: layout.isFirst, isLast: layout.isLast, isSelected: isSelected)
                        // The whole cell takes the right-click, not only its text (D-141 note 2026-12-02).
                        .contentShape(Rectangle())
                        .modifier(DataGridCellHelp(text: display?.tooltip))
                        .contextMenu { menu(menuCell) }
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { [hover, key] inside in hover.pointer(inside, over: key) }
        .modifier(DataRowGestures(rowID: rowID, model: model))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

extension DataGridRow {
    private func menu(_ cell: DataGridMenuCell) -> DataGridRowMenu {
        DataGridRowMenu(rowID: rowID, values: values, columns: columns.map(\.column), model: model, cell: cell)
    }
}

/// The cell a row menu was opened on (D-141): its column, its stored value (what the filters compare) and, under a
/// custom capability's alias (D-132), the text it shows.
struct DataGridMenuCell {
    let column: GridColumn
    let value: JSONValue
    let label: String?
}

/// A cell's hover text when it has one (D-132: the stored slug under an alias name); none otherwise.
private struct DataGridCellHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text {
            content.help(text)
        } else {
            content
        }
    }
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

/// The row's context menu. Its own view, so what it reads from the model (mode, columns, selection) ties only the
/// menu to those properties, never the row.
struct DataGridRowMenu: View {
    let rowID: Int64?
    let values: [JSONValue]
    let columns: [GridColumn]
    let model: DataModel
    /// The cell right-clicked: its "Filter for …" / "Exclude …" lead the menu (D-141); none in query mode.
    var cell: DataGridMenuCell?

    var body: some View {
        let object = DataFormat.rowObject(columns: columns, values: values)
        let quick = quickItems
        if let cell, !quick.isEmpty {
            QuickFilterMenu(items: quick) { [model, name = cell.column.name] filters in
                Task { await model.replaceFilters(on: name, with: filters.filter { $0.column == name }) }
            }
            Divider()
        }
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

    /// D-141's lines for `cell`, over the open table's filters; none for a query result or a value no filter names.
    private var quickItems: [QuickFilterItem] {
        guard let cell, !model.isQueryMode,
              let value = QuickFilter.value(of: cell.value, type: cell.column.type)
        else { return [] }
        return QuickFilter.items(
            column: TableFilterColumn(cell.column), value: value, filters: model.grid.filters, label: cell.label
        )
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
}
