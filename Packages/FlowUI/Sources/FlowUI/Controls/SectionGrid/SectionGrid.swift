// SectionGrid — the table the section lists draw themselves (D-106): Devices, Credentials, the Data overview and the
// Dashboards list, in the look of the system table they replace (D-102, `Metrics.TableLook`). The system `Table` cannot
// host a control in its header, so the Excel-style header menus need this. A section configures it with its row
// values, columns (`SectionGridColumn`), the sort and selection its model owns, how a row opens, an optional closing
// group, a row menu, an empty-state overlay and the header accessory of D-106.
//
// What it does, as the system table did: a sticky header whose click sorts (ascending first, again reverses) with the
// chevron after the sorted title; columns that share the width (ideal widths scaled to fill, never below their
// minimums, sideways scrolling below that), resizable from a header's trailing edge (double-click resets); 28 pt rows
// with inset separators and the accent selection with rounded ends (`dataGridCellChrome`); single selection, opening
// by a click or a double click and ↩; ↑ ↓ Home End ⌥↑ ⌥↓ → ← Space while focused; a context menu that selects its
// row first; the closing group (D-84) as its own stop; lazy rows in a top-leading scroll view.
//
// What it does not (yet): type-to-select, multiple selection, column reordering, horizontal-scroll-aware sticky
// columns. The system table's focus ring is not drawn (as in the Data grid).
//
// Keeping it cheap (the Data grid's rules, `Packages/FlowUI/CLAUDE.md`): each row is an `Equatable`
// `SectionGridRow` keyed by `Row.ID`; header hover lives in `SectionGridHeaderHover`, read only by header cells; the
// row callbacks and cell builders sit in `SectionGridActions`, a reference rows compare by identity.
//
// A disabled grid (`.disabled(true)`, the environment's `isEnabled`) takes no keyboard focus and no key: the Devices
// table stays in the hierarchy, hidden and disabled, while a device page is open, and must not move or open anything.

import SwiftUI

struct SectionGrid<Row: Identifiable & Equatable>: View {
    let label: String
    let rows: [Row]
    let columns: [SectionGridColumn<Row>]
    @Binding var sort: SectionGridSort
    @Binding var selection: Row.ID?
    var activation: SectionGridActivation
    var onOpen: (Row.ID) -> Void
    var group: SectionGridGroup<Row>?
    /// A value every cell may depend on besides its row (a clock, a lead capability); a change redraws every row.
    var context: AnyHashable
    var columnWidths: Binding<[String: CGFloat]>?
    var headerAccessory: ((_ columnID: String, _ isHeaderHovered: Bool) -> AnyView)?
    var onWidthChange: ((CGFloat) -> Void)?
    var rowMenu: (@MainActor (Row) -> AnyView)?
    var emptyState: AnyView?

    @State private var actions = SectionGridActions<Row>()
    @State private var hover: SectionGridHeaderHover
    @State private var ownWidths: [String: CGFloat] = [:]
    @State private var tableFrame: CGRect = .zero
    /// The closing group's header is the keyboard's stop; the selection binding (a row id) cannot say so.
    @State private var groupHeaderSelected = false
    /// Keyboard focus lives in `SectionGridFocus`, so focus moving in or out re-evaluates nothing here.
    @State private var focusRequest = SectionGridFocusRequest()
    @Environment(\.isEnabled) private var isEnabled
    /// The host of the table's header menus (D-106), if any; read only in the key handler, so opening a menu
    /// re-evaluates nothing here.
    @Environment(\.tableHeaderMenuCenter) private var menuCenter

    /// - Parameters:
    ///   - label: the table's accessibility label ("Credentials").
    ///   - columnWidths: where dragged widths are kept (a model that lives for the window); `nil` keeps them in this
    ///     view's state.
    ///   - headerAccessory: D-106's header menu per column; `nil` draws no trailing slot.
    ///   - onWidthChange: the table's width on every layout change (`DevicesModel.tableWidth`).
    ///   - rowMenu: the row's context menu.
    ///   - emptyState: shown under the header while there are no rows (nor a group).
    init(
        _ label: String,
        rows: [Row],
        columns: [SectionGridColumn<Row>],
        sort: Binding<SectionGridSort>,
        selection: Binding<Row.ID?>,
        activation: SectionGridActivation = .singleClick,
        onOpen: @escaping (Row.ID) -> Void,
        group: SectionGridGroup<Row>? = nil,
        context: AnyHashable = 0,
        columnWidths: Binding<[String: CGFloat]>? = nil,
        headerAccessory: ((_ columnID: String, _ isHeaderHovered: Bool) -> AnyView)? = nil,
        onWidthChange: ((CGFloat) -> Void)? = nil,
        rowMenu: (@MainActor (Row) -> AnyView)? = nil,
        emptyState: AnyView? = nil,
        hover: SectionGridHeaderHover? = nil
    ) {
        self.label = label
        self.rows = rows
        self.columns = columns
        _sort = sort
        _selection = selection
        self.activation = activation
        self.onOpen = onOpen
        self.group = group
        self.context = context
        self.columnWidths = columnWidths
        self.headerAccessory = headerAccessory
        self.onWidthChange = onWidthChange
        self.rowMenu = rowMenu
        self.emptyState = emptyState
        _hover = State(initialValue: hover ?? SectionGridHeaderHover())
    }

    private var widths: Binding<[String: CGFloat]> {
        columnWidths ?? $ownWidths
    }

    private var groupExpanded: Bool {
        group?.isExpanded.wrappedValue ?? false
    }

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.grid() // swiftlint:disable:this redundant_discardable_let
        #endif
        let visible = columns.filter { !$0.isHidden }
        let layout = SectionGridColumnLayout.layout(
            visible.map(\.widthSpec), alignments: visible.map(\.alignment), tableWidth: tableFrame.width,
            overrides: widths.wrappedValue
        )
        let items = items
        let current = currentStop
        let _ = refreshActions() // swiftlint:disable:this redundant_discardable_let
        ScrollViewReader { proxy in
            TopLeadingScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        ForEach(items) { item in
                            row(item, layout: layout, current: current)
                        }
                    } header: {
                        header(visible, layout: layout)
                    }
                }
            }
            .modifier(SectionGridFocus(isEnabled: isEnabled, request: focusRequest) { press in
                handle(press, items: items, proxy: proxy)
            })
        }
        .overlay {
            if items.isEmpty, let emptyState {
                emptyState
                    .padding(.top, DesignTokens.Metrics.TableLook.headerHeight)
            }
        }
        .background(DesignTokens.Colors.surface)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            let widthChanged = frame.width != tableFrame.width
            tableFrame = frame
            if widthChanged {
                onWidthChange?(frame.width)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    // MARK: Rows

    /// Rows in display order, then the closing group's header and, while it is open, its rows.
    private var items: [SectionGridItem<Row>] {
        var items = rows.map(SectionGridItem.row)
        if let group {
            items.append(.groupHeader)
            if group.isExpanded.wrappedValue {
                items += group.rows.map(SectionGridItem.row)
            }
        }
        return items
    }

    private var currentStop: SectionGridStop<Row.ID>? {
        if let selection {
            return .row(selection)
        }
        return groupHeaderSelected && group != nil ? .groupHeader : nil
    }

    @ViewBuilder
    private func row(
        _ item: SectionGridItem<Row>, layout: [SectionGridColumnLayout], current: SectionGridStop<Row.ID>?
    ) -> some View {
        switch item {
        case let .row(value):
            SectionGridRow(
                row: value, columns: layout, isSelected: current == .row(value.id), context: context, actions: actions
            )
            .equatable()
        case .groupHeader:
            if let group {
                SectionGridGroupHeaderRow(
                    title: group.title, count: group.count, isExpanded: group.isExpanded.wrappedValue,
                    columns: layout, isSelected: current == .groupHeader, context: context, actions: actions
                )
                .equatable()
            }
        }
    }

    /// Hands the rows this evaluation's builders and callbacks. Writing the actions object invalidates nothing.
    private func refreshActions() -> Bool {
        actions.cells = Dictionary(columns.map { ($0.id, $0.cell) }, uniquingKeysWith: { first, _ in first })
        actions.menu = rowMenu
        actions.groupHeaderCell = group?.headerCell
        actions.click = { stop in click(stop) }
        actions.secondaryClick = { id in select(.row(id)) }
        actions.open = { id in
            select(.row(id))
            onOpen(id)
        }
        actions.toggleGroup = { toggleGroup() }
        return true
    }

    private func click(_ stop: SectionGridStop<Row.ID>) {
        guard isEnabled else { return }
        focusRequest.request()
        let outcome = actions.clicks.click(stop, at: ProcessInfo.processInfo.systemUptime, activation: activation)
        select(stop)
        guard outcome == .selectAndOpen else { return }
        switch stop {
        case let .row(id): onOpen(id)
        case .groupHeader: toggleGroup()
        }
    }

    private func select(_ stop: SectionGridStop<Row.ID>) {
        switch stop {
        case let .row(id):
            groupHeaderSelected = false
            if selection != id {
                selection = id
            }
        case .groupHeader:
            groupHeaderSelected = true
            if selection != nil {
                selection = nil
            }
        }
    }

    private func toggleGroup() {
        setGroupExpanded(!groupExpanded)
    }

    /// Collapsing the group with one of its rows selected moves the selection to the group's header.
    private func setGroupExpanded(_ expanded: Bool) {
        guard let group else { return }
        if !expanded, let selection, group.rows.contains(where: { $0.id == selection }) {
            select(.groupHeader)
        }
        group.isExpanded.wrappedValue = expanded
    }

    // MARK: Keyboard

    private func handle(
        _ press: KeyPress, items: [SectionGridItem<Row>], proxy: ScrollViewProxy
    ) -> KeyPress.Result {
        // While a header menu is open, ↑ ↓ ↩ Space belong to the menu (D-106): the grid stands down.
        guard isEnabled, menuCenter?.openColumn == nil, !press.modifiers.contains(.command),
              !press.modifiers.contains(.control), let key = Self.gridKey(press) else { return .ignored }
        let stops = items.map(\.id)
        let groupRows = group.map { Set($0.rows.map(\.id)) }
        guard let command = SectionGridKeys.command(
            key, current: currentStop, stops: stops, groupRows: groupRows, groupExpanded: groupExpanded
        ) else {
            return .ignored
        }
        switch command {
        case let .select(stop):
            select(stop)
            proxy.scrollTo(stop)
        case let .open(id):
            onOpen(id)
        case let .setGroupExpanded(expanded):
            setGroupExpanded(expanded)
        }
        return .handled
    }

    /// The grid key for a press: ⌥↑ / ⌥↓ jump like Home / End.
    static func gridKey(_ press: KeyPress) -> SectionGridKey? {
        let option = press.modifiers.contains(.option)
        return switch press.key {
        case .upArrow: option ? .home : .up
        case .downArrow: option ? .end : .down
        case .home: .home
        case .end: .end
        case .leftArrow: .left
        case .rightArrow: .right
        case .return: .returnKey
        case .space: .space
        default: nil
        }
    }

    // MARK: Header

    private func header(_ visible: [SectionGridColumn<Row>], layout: [SectionGridColumnLayout]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(zip(visible, layout)), id: \.1.id) { column, place in
                SectionGridHeaderCell(
                    columnID: column.id,
                    title: column.title,
                    width: place.width,
                    alignment: column.alignment,
                    isSortable: column.isSortable,
                    sortedAscending: sort.column == column.id ? sort.ascending : nil,
                    hover: hover,
                    hoverFlag: hover.flag(column.id),
                    accessory: headerAccessory,
                    onSort: { sort = sort.toggled(by: column.id) },
                    onResize: { widths.wrappedValue[column.id] = SectionGridWidths.dragged(column.widthSpec, to: $0) },
                    onResetWidth: { widths.wrappedValue[column.id] = nil }
                )
                .dataGridCellChrome(isFirst: place.isFirst, isLast: place.isLast, showsSeparator: false)
            }
        }
        .background(DesignTokens.Colors.surface)
        // The table's leading edge in global coordinates: a header menu extends left from its button only as far as
        // this, else it flips to its column's leading edge (D-106, `TableHeaderMenuPlacement`).
        .environment(\.tableLeadingEdge, tableFrame.minX)
    }
}

// MARK: - Preview

private struct SectionGridPreviewItem: Identifiable, Equatable {
    let id: Int
    let name: String
    let room: String
    let count: Int
}

private struct SectionGridPreview: View {
    @State private var sort = SectionGridSort(column: "name")
    @State private var selection: Int? = 2
    @State private var expanded = true

    private let rows = [
        SectionGridPreviewItem(id: 1, name: "Counter strip", room: "Kitchen", count: 3),
        SectionGridPreviewItem(id: 2, name: "Den blinds", room: "Den", count: 1),
        SectionGridPreviewItem(id: 3, name: "Reading lamp", room: "Den", count: 12),
    ]

    var body: some View {
        SectionGrid(
            "Preview",
            rows: rows,
            columns: [
                SectionGridColumn("Name", id: "name", width: (120, 180)) { item in
                    SectionGridText(item.name, style: .primary)
                },
                SectionGridColumn("Room", id: "room", width: (80, 120)) { item in
                    SectionGridText(item.room)
                },
                SectionGridColumn("Uses", id: "count", width: (56, 72), alignment: .numeric) { item in
                    SectionGridText("\(item.count)", isNumeric: true)
                },
            ],
            sort: $sort,
            selection: $selection,
            onOpen: { _ in },
            group: SectionGridGroup(
                title: "Other accessories", count: 1, isExpanded: $expanded,
                rows: [SectionGridPreviewItem(id: 9, name: "Bridge", room: "Hall", count: 0)]
            ) { column in
                if column == "name" {
                    SectionGridText("Other accessories", style: .primary)
                }
            }
        )
        .frame(height: DesignTokens.Metrics.TableLook.headerHeight + 6 * DesignTokens.Metrics.TableLook.rowHeight)
    }
}

#Preview("Section grid") {
    ControlPreviewPair {
        SectionGridPreview()
    }
}

#Preview("Section grid, empty") {
    ControlPreviewPair {
        SectionGrid(
            "Empty",
            rows: [SectionGridPreviewItem](),
            columns: [
                SectionGridColumn("Name", id: "name", width: (120, 180)) { item in SectionGridText(item.name) },
            ],
            sort: .constant(SectionGridSort(column: "name")),
            selection: .constant(nil),
            onOpen: { _ in },
            emptyState: AnyView(SectionPlaceholder(symbol: "magnifyingglass", title: "No matches", message: "Nothing."))
        )
        .frame(height: DesignTokens.Metrics.TableLook.headerHeight * 4)
    }
}
