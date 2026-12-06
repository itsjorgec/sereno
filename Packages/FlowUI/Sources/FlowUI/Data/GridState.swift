// GridState — the Data tab grid's view state (DESIGN §10 "Table view"): filters, quick search, multi-sort,
// column order/visibility/pin/widths, density and paging. A value type, UIKit-free and tested on macOS.

import CoreGraphics
import FlowStore
import Foundation

/// Metrics of the Data tab that DESIGN §2 does not name, taken from mockup 04 (`.dgrid`, `DEFAULT_W`).
enum DataMetrics {
    /// Default column widths per type (mockup 04 `DEFAULT_W`); `id` is narrower.
    static func defaultWidth(for type: ColumnType, name: String) -> CGFloat {
        if name == "id" {
            return 72
        }
        return switch type {
        case .number: 96
        case .text: 150
        case .boolean: 84
        case .datetime: 196
        case .json: 340
        }
    }

    /// The narrowest and widest a column can be dragged.
    static let columnWidthRange: ClosedRange<CGFloat> = 48 ... 900
    /// `table.dgrid th { height: 26px }`: the CSV import previews and the older hand-made lists. The Data grid and
    /// the table panel use `DesignTokens.Metrics.TableLook.headerHeight` (D-102).
    static let headerHeight: CGFloat = 26
    /// `.jpre { max-height: 200px }`: an expanded JSON cell scrolls past this.
    static let expandedJSONMaxHeight: CGFloat = 200
    /// `.qeditor` default and limits (mockup 04 `.qeditor`, `q-grip`).
    static let queryEditorHeight: CGFloat = 96
    /// The search fields' width in the Data toolbars (`.search-field { max-width: 200px }`).
    static let searchWidth: CGFloat = 200
    /// Monospace size for ids, timestamps and JSON in the grid (`td.mono { font-size: 11px }`).
    static let monoSize: CGFloat = 11
    /// Monospace size for a JSON cell in the grid: 12 pt mono reads at the size of 13 pt body text (D-102).
    static let cellMonoSize: CGFloat = 12
    /// How many rows the import preview shows.
    static let importPreviewRows = 20
    /// The sort-order badge and small tag size (`.th-ord`, `.th-type { font-size: 9px }`).
    static let badgeSize: CGFloat = 9
}

/// Compact or Comfortable rows (DESIGN §10 "Density").
public enum DataDensity: String, CaseIterable, Sendable, Hashable {
    case compact
    case comfortable

    public var label: String {
        switch self {
        case .compact: "Compact"
        case .comfortable: "Comfortable"
        }
    }

    /// A grid row's height: the system table's row (D-102), and one `sp2` more for Comfortable.
    var rowHeight: CGFloat {
        switch self {
        case .compact: DesignTokens.Metrics.TableLook.rowHeight
        case .comfortable: DesignTokens.Metrics.TableLook.rowHeight + DesignTokens.Spacing.sp2
        }
    }

    /// Vertical cell padding (`td { padding: 3px }`, `.is-comfortable td { padding: 7px }`), for the CSV import
    /// previews; the grid's rows use `rowHeight`.
    var verticalPadding: CGFloat {
        switch self {
        case .compact: 3
        case .comfortable: 7
        }
    }
}

/// A column as the grid shows it — a table column or a query-result column.
public struct GridColumn: Sendable, Hashable, Identifiable {
    public let name: String
    public let type: ColumnType
    /// A generated (declared or promoted) column.
    public let isGenerated: Bool

    public var id: String {
        name
    }

    public init(name: String, type: ColumnType, isGenerated: Bool = false) {
        self.name = name
        self.type = type
        self.isGenerated = isGenerated
    }

    init(_ info: ColumnInfo) {
        self.init(name: info.name, type: info.type, isGenerated: info.isGenerated)
    }

    /// Monospace for JSON only (D-102): ids, numbers and timestamps use the body font with tabular digits, as the
    /// system table draws text.
    public var isMonospaced: Bool {
        type == .json
    }

    /// Tabular digits for ids, numbers and timestamps, so a column of them lines up.
    public var usesTabularDigits: Bool {
        name == "id" || type == .number || type == .datetime
    }

    /// Numbers align right with tabular digits (`td.num`).
    public var isNumeric: Bool {
        type == .number
    }

    /// The short type tag (mockup 04 `TYPE_TAG`) the Columns popover shows; the header shows the name only (D-170).
    public var typeTag: String {
        DataFormat.typeTag(type)
    }
}

/// One sort key's header badge: the arrow, and the order number when there is more than one key.
public struct SortBadge: Sendable, Hashable {
    public let ascending: Bool
    public let order: Int?
}

/// The grid's view state (DESIGN §10).
public struct GridState: Sendable, Hashable {
    public static let pageSizes = [25, 50, 100, 500]

    public var filters: [RowFilter] = []
    public var search = ""
    /// Primary key first; ⇧-click appends secondary keys.
    public var sort: [RowSort] = []
    /// Every known column, in display order.
    public var columnOrder: [String] = []
    public var hidden: Set<String> = []
    /// Freeze `id` at the leading edge (DESIGN §10 "frozen id", "pin id").
    public var pinID = true
    public var widths: [String: CGFloat] = [:]
    public var density: DataDensity = .compact
    public var pageSize = 25
    public var pageIndex = 0

    public init() {}

    // MARK: Columns

    /// Adopts a table's columns: known columns keep their place, new ones follow in the default order (`id`,
    /// `created_at`, generated columns, `updated_at`, `data`), and vanished ones are dropped.
    public mutating func adopt(_ columns: [GridColumn]) {
        let names = Set(columns.map(\.name))
        let kept = columnOrder.filter(names.contains)
        columnOrder = kept + Self.defaultOrder(columns).filter { !kept.contains($0) }
        hidden = hidden.intersection(names)
        sort = sort.filter { names.contains($0.column) }
        filters = filters.filter { names.contains($0.column) }
    }

    static func defaultOrder(_ columns: [GridColumn]) -> [String] {
        let generated = columns.filter(\.isGenerated).map(\.name)
        let builtIns = ["id", "created_at"] + generated + ["updated_at", "data"]
        let rest = columns.map(\.name).filter { !builtIns.contains($0) }
        return builtIns.filter { name in columns.contains { $0.name == name } } + rest
    }

    /// The columns to draw, in order, hidden ones left out; a pinned `id` comes first.
    public func visibleColumns(_ columns: [GridColumn]) -> [GridColumn] {
        let byName = Dictionary(columns.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered = columnOrder.compactMap { byName[$0] }
        ordered += columns.filter { !columnOrder.contains($0.name) }
        ordered = ordered.filter { !hidden.contains($0.name) }
        if pinID, let index = ordered.firstIndex(where: { $0.name == "id" }), index > 0 {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return ordered
    }

    /// Whether the first visible column is frozen.
    public func isFrozen(_ column: GridColumn) -> Bool {
        pinID && column.name == "id"
    }

    public mutating func setHidden(_ column: String, _ isHidden: Bool) {
        if isHidden {
            hidden.insert(column)
        } else {
            hidden.remove(column)
        }
    }

    /// Moves `column` one place earlier (`-1`) or later (`+1`) in the order.
    public mutating func move(_ column: String, by offset: Int) {
        guard let index = columnOrder.firstIndex(of: column) else { return }
        let target = min(max(0, index + offset), columnOrder.count - 1)
        guard target != index else { return }
        columnOrder.insert(columnOrder.remove(at: index), at: target)
    }

    public func width(of column: GridColumn) -> CGFloat {
        widths[column.name] ?? DataMetrics.defaultWidth(for: column.type, name: column.name)
    }

    public mutating func resize(_ column: String, to width: CGFloat) {
        let range = DataMetrics.columnWidthRange
        widths[column] = min(max(width, range.lowerBound), range.upperBound)
    }

    // MARK: Sort

    /// Click sorts by `column` alone (again flips it); ⇧-click (`additive`) adds it as the next key, flips it
    /// when it is already a key, and removes it on the click after descending.
    public mutating func toggleSort(_ column: String, additive: Bool) {
        let existing = sort.firstIndex { $0.column == column }
        if additive {
            if let existing {
                if sort[existing].ascending {
                    sort[existing].ascending = false
                } else {
                    sort.remove(at: existing)
                }
            } else {
                sort.append(RowSort(column: column))
            }
        } else if sort.count == 1, let existing {
            sort[existing].ascending.toggle()
        } else {
            sort = [RowSort(column: column, ascending: existing.map { !sort[$0].ascending } ?? true)]
        }
        pageIndex = 0
    }

    public func badge(for column: String) -> SortBadge? {
        guard let index = sort.firstIndex(where: { $0.column == column }) else { return nil }
        return SortBadge(ascending: sort[index].ascending, order: sort.count > 1 ? index + 1 : nil)
    }

    // MARK: Filters

    public var query: RowQuery {
        RowQuery(filters: filters, search: search, sort: sort)
    }

    public mutating func upsertFilter(_ filter: RowFilter) {
        if let index = filters.firstIndex(where: { $0.id == filter.id }) {
            filters[index] = filter
        } else {
            filters.append(filter)
        }
        pageIndex = 0
    }

    public mutating func removeFilter(_ id: UUID) {
        filters.removeAll { $0.id == id }
        pageIndex = 0
    }

    /// A header menu's Apply (D-106): every filter on `column` gives way to `replacements`, which take the place of
    /// the first one removed (the end when there was none), so the chips keep their order.
    public mutating func replaceFilters(on column: String, with replacements: [RowFilter]) {
        let at = filters.firstIndex { $0.column == column }
        filters.removeAll { $0.column == column }
        filters.insert(contentsOf: replacements, at: min(at ?? filters.count, filters.count))
        pageIndex = 0
    }

    /// A header menu's sort row: `column` alone, in that direction.
    public mutating func setSort(_ column: String, ascending: Bool) {
        sort = [RowSort(column: column, ascending: ascending)]
        pageIndex = 0
    }

    /// The header menu's view of a column's sort: whether it is a key and which way.
    func headerSort(for column: String) -> TableHeaderSort {
        guard let key = sort.first(where: { $0.column == column }) else { return .none }
        return key.ascending ? .ascending : .descending
    }

    // MARK: Paging

    public var offset: Int {
        pageIndex * pageSize
    }

    public mutating func setPageSize(_ size: Int) {
        guard Self.pageSizes.contains(size), size != pageSize else { return }
        let firstRow = offset
        pageSize = size
        pageIndex = firstRow / size
    }

    public func pageCount(matching: Int) -> Int {
        max(1, (matching + pageSize - 1) / pageSize)
    }

    public func canGoBack() -> Bool {
        pageIndex > 0
    }

    public func canGoForward(matching: Int) -> Bool {
        pageIndex + 1 < pageCount(matching: matching)
    }

    /// Keeps the page inside the matching rows after a delete or a narrower filter.
    public mutating func clampPage(matching: Int) {
        pageIndex = min(pageIndex, pageCount(matching: matching) - 1)
    }
}
