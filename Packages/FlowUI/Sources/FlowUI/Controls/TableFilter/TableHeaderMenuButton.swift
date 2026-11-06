// TableHeaderMenuButton — the button in a header cell's trailing slot and the menu it opens (D-106; mockup 07
// `.th-menu`, `openHeaderMenu`). Used by the Data grid and, in wave 2, by the section grid's `headerAccessory`.
//
// The button shows while the header is hovered or focused, while its menu is open, and always while the column is
// filtered (then filled with the accent and showing the filter glyph). A click opens the menu; the rest of the header
// still sorts.
//
// Why not `.popover`: on Catalyst a SwiftUI popover is a `UIPopoverPresentationController` with an arrow, centred on
// its anchor where there is room; it cannot line its trailing edge up with the button's (the owner's correction 2).
// So a table that shows header menus puts `.tableHeaderMenuHost(_:)` on a view that encloses the table (outside its
// scroll view): the host draws the open menu in an overlay above the grid and its sticky header, where the scroll
// view cannot clip it, at the place `TableHeaderMenuPlacement` computes from the frames the button and its header
// cell measured. A click outside the menu (anywhere over the host) or ⎋ closes it. Without a host up the hierarchy
// the button falls back to the system popover, so it is still self-contained.
//
// Frames are measured into plain reference boxes (`TableHeaderAnchorBox`), not state: a horizontal scroll moves every
// header cell, and writing state there would redraw the headers on every scroll tick. The menu is placed from the
// frames measured when it opened, so it closes when they stop being true: when its button moves (a horizontal scroll,
// a column resized, the header pushed down), when the host's frame changes (the window resized), and when its column
// leaves the table.
//
// Each presentation has its own identity, so a menu opened over another (a chip or a second header button, without a
// close in between) starts from its own column's state, never the previous menu's.
//
// Focus: the menu's field takes the keyboard while it is open. When it closes (Apply, Cancel, ⎋, a sort row, a click
// outside) the center posts a `focusRequest`: back to the header button when the menu was opened from the keyboard
// (the button had focus), else back to the table, so ↑ ↓ work at once. The button answers its own requests; a table
// answers `.table` by putting `.tableHeaderMenuReturnsFocus($focused)` on its focusable view.

import FlowStore
import Observation
import SwiftUI

/// Which header menu is open, and the request to open one (a chip reopening its column's menu). One per table host.
@MainActor
@Observable
final class TableHeaderMenuCenter {
    struct Presentation {
        /// One per opening: the drawn menu's identity, so its staged state never carries over to the next menu.
        let id = UUID()
        let columnID: String
        /// The button's and its header cell's frames in global coordinates, and the table's leading edge.
        let button: CGRect
        let column: CGRect
        let tableLeadingEdge: CGFloat?
        let content: AnyView
        /// Where the keyboard goes when this menu closes.
        var returnFocus: FocusReturn = .table
    }

    /// Where the keyboard goes when a menu closes: the table (the menu was opened with the pointer or from a chip),
    /// or the header button of a column (it was opened from the keyboard).
    enum FocusReturn: Equatable, Sendable {
        case table
        case button(String)
    }

    /// One "take the keyboard back" request; the generation makes two equal requests in a row two changes.
    struct FocusRequest: Equatable, Sendable {
        let target: FocusReturn
        let generation: Int
    }

    private(set) var presented: Presentation?
    /// The latest request to give the keyboard back, posted as a menu closes.
    private(set) var focusRequest: FocusRequest?
    /// A column whose menu should open (its button opens it and clears this).
    private(set) var pendingOpen: String?

    var openColumn: String? {
        presented?.columnID
    }

    func present(_ presentation: Presentation) {
        presented = presentation
    }

    /// Closes the open menu and, unless the table itself is going away, asks for the keyboard back.
    func dismiss(restoringFocus: Bool = true) {
        guard let closing = presented else { return }
        presented = nil
        if restoringFocus {
            requestFocus(closing.returnFocus)
        }
    }

    /// Posts a request to give the keyboard to `target` (also used by the system-popover fallback).
    func requestFocus(_ target: FocusReturn) {
        focusRequest = FocusRequest(target: target, generation: (focusRequest?.generation ?? 0) + 1)
    }

    /// Asks the header button of `column` to open its menu (a chip was clicked). Returns whether a button for it is
    /// on screen to answer (`registered`); the caller falls back to the Filter editor when not.
    @discardableResult
    func requestOpen(_ column: String) -> Bool {
        guard registered[column, default: 0] > 0 else { return false }
        pendingOpen = column
        return true
    }

    func clearRequest() {
        pendingOpen = nil
    }

    /// The columns whose header buttons are on screen, counted: a rebuilt header can show a column's new button
    /// before the old one goes, and the old one's leaving must not unregister the column.
    @ObservationIgnored private var registered: [String: Int] = [:]

    func register(_ column: String) {
        registered[column, default: 0] += 1
    }

    /// A button left. When it was the column's last one and that column's menu is open, the menu closes a turn later
    /// unless a button for the column came back meanwhile (a rebuild, not a column leaving).
    func unregister(_ column: String) {
        let count = registered[column, default: 0] - 1
        registered[column] = count > 0 ? count : nil
        guard count <= 0, openColumn == column else { return }
        Task { @MainActor [weak self] in
            self?.closeIfGone(column)
        }
    }

    /// Closes the open menu of `column` when no button for it is on screen.
    func closeIfGone(_ column: String) {
        guard registered[column] == nil, openColumn == column else { return }
        dismiss()
    }
}

/// A frame measured without redrawing anything (a plain box the measuring view writes into).
@MainActor
final class TableHeaderAnchorBox {
    var frame: CGRect = .zero
}

extension EnvironmentValues {
    /// The host that draws header menus for the table below it (`tableHeaderMenuHost(_:)`).
    @Entry var tableHeaderMenuCenter: TableHeaderMenuCenter?
    /// The header cell around a header button, measured by `tableHeaderColumnAnchor()`; the menu flips to its leading
    /// edge and opens under its bottom edge.
    @Entry var tableHeaderColumnAnchor: TableHeaderAnchorBox?
}

extension View {
    /// Draws the header menus of the tables inside this view (see `TableHeaderMenuButton`). Put it on a view that
    /// encloses the table and its scroll view; a click anywhere over it outside the menu closes the menu.
    func tableHeaderMenuHost(_ center: TableHeaderMenuCenter) -> some View {
        modifier(TableHeaderMenuHost(center: center))
    }

    /// Marks this view as a header cell for the header button inside it: the menu opens under it and, flipped, at
    /// its leading edge.
    func tableHeaderColumnAnchor() -> some View {
        modifier(TableHeaderColumnAnchor())
    }

    /// Gives the keyboard back to this table (`focus`) when a header menu opened with the pointer closes (D-106), so
    /// ↑ ↓ work at once. Put it on the table's focusable view, inside `tableHeaderMenuHost`. A disabled table (the
    /// Devices table hidden under a device page) takes nothing back (`isEnabled`).
    func tableHeaderMenuReturnsFocus(_ focus: FocusState<Bool>.Binding, isEnabled: Bool = true) -> some View {
        modifier(TableHeaderMenuFocusReturn(focus: focus, isEnabled: isEnabled))
    }
}

struct TableHeaderMenuFocusReturn: ViewModifier {
    let focus: FocusState<Bool>.Binding
    let isEnabled: Bool
    @Environment(\.tableHeaderMenuCenter) private var center

    /// Whether a table answers `request` by taking the keyboard: a request for the table, while it is enabled.
    static func takesFocus(_ request: TableHeaderMenuCenter.FocusRequest?, isEnabled: Bool) -> Bool {
        isEnabled && request?.target == .table
    }

    func body(content: Content) -> some View {
        content.onChange(of: center?.focusRequest) { _, request in
            if Self.takesFocus(request, isEnabled: isEnabled) {
                focus.wrappedValue = true
            }
        }
    }
}

private struct TableHeaderColumnAnchor: ViewModifier {
    @State private var box = TableHeaderAnchorBox()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [box] in box.frame = $0 }
            .environment(\.tableHeaderColumnAnchor, box)
    }
}

private struct TableHeaderMenuHost: ViewModifier {
    let center: TableHeaderMenuCenter
    @State private var frame = TableHeaderAnchorBox()

    func body(content: Content) -> some View {
        content
            .environment(\.tableHeaderMenuCenter, center)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [frame, center] new in
                // The menu was placed in the old frame (a window resize): close it rather than leave it misplaced.
                let moved = frame.frame != .zero && frame.frame != new
                frame.frame = new
                if moved {
                    center.dismiss()
                }
            }
            .overlay(alignment: .topLeading) { TableHeaderMenuOverlay(center: center, host: frame) }
            .onDisappear { center.dismiss(restoringFocus: false) }
    }
}

/// The open menu over the host, and the transparent layer around it that closes it on a click. Only this view
/// reads which menu is open, so opening one redraws nothing else.
private struct TableHeaderMenuOverlay: View {
    let center: TableHeaderMenuCenter
    let host: TableHeaderAnchorBox
    @State private var menuSize = CGSize(width: DesignTokens.Metrics.HeaderMenu.width, height: 0)

    var body: some View {
        if let presented = center.presented {
            let bounds = host.frame
            let origin = TableHeaderMenuPlacement.origin(
                button: presented.button, column: presented.column, tableMinX: presented.tableLeadingEdge,
                menu: menuSize, bounds: bounds
            )
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { center.dismiss() }
                    .accessibilityHidden(true)
                presented.content
                    .id(presented.id)
                    .environment(
                        \.tableHeaderMenuAvailableHeight,
                        TableHeaderMenuPlacement.availableHeight(top: origin.y, bounds: bounds)
                    )
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { menuSize = $0 }
                    .offset(x: origin.x - bounds.minX, y: origin.y - bounds.minY)
            }
        }
    }
}

/// The header button plus its menu, self-contained (the contract of D-106 between the Data grid and the section
/// grid).
struct TableHeaderMenuButton: View {
    let column: TableFilterColumn
    let isHeaderHovered: Bool
    /// `nil`: the column cannot sort (JSON).
    let sort: TableHeaderSort?
    /// The table's current filters, every column.
    let filters: [RowFilter]
    let values: (TableValueQuery) async -> TableValueList
    let onSort: (_ ascending: Bool) -> Void
    /// Replaces this column's filters (an empty list removes them).
    let onApply: (_ filtersForThisColumn: [RowFilter]) -> Void
    /// `false`: the menu only sorts (a query result).
    var canFilter = true

    @Environment(\.tableHeaderMenuCenter) private var center
    @Environment(\.tableHeaderColumnAnchor) private var columnAnchor
    @Environment(\.tableLeadingEdge) private var tableLeadingEdge
    @Environment(\.colorScheme) private var colorScheme
    @State private var anchor = TableHeaderAnchorBox()
    @State private var showsPopover = false
    /// The fallback popover was opened from the keyboard (focus goes back to the button when it closes).
    @State private var popoverFromKeyboard = false
    @FocusState private var isFocused: Bool

    private typealias Size = DesignTokens.Metrics.HeaderMenu

    init(
        column: TableFilterColumn,
        isHeaderHovered: Bool,
        sort: TableHeaderSort?,
        filters: [RowFilter],
        values: @escaping (TableValueQuery) async -> TableValueList,
        onSort: @escaping (_ ascending: Bool) -> Void,
        onApply: @escaping (_ filtersForThisColumn: [RowFilter]) -> Void,
        canFilter: Bool = true
    ) {
        self.column = column
        self.isHeaderHovered = isHeaderHovered
        self.sort = sort
        self.filters = filters
        self.values = values
        self.onSort = onSort
        self.onApply = onApply
        self.canFilter = canFilter
    }

    private var isFiltered: Bool {
        canFilter && filters.contains { $0.column == column.id }
    }

    private var isOpen: Bool {
        showsPopover || center?.openColumn == column.id
    }

    private var isShown: Bool {
        isHeaderHovered || isFocused || isOpen || isFiltered
    }

    var body: some View {
        Button(action: toggle) {
            Image(systemName: isFiltered ? "line.3.horizontal.decrease" : "chevron.down")
                .font(DesignTokens.Typography.ui(Size.buttonGlyph, weight: .semibold))
                .foregroundStyle(glyphColor)
                .frame(width: Size.buttonSize, height: Size.buttonSize)
                .background(fill, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill))
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
                        .strokeBorder(isFiltered ? DesignTokens.Colors.accent : DesignTokens.Colors.border)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .opacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { [anchor, center, id = column.id] new in
            // The open menu was placed from the old frame: a horizontal scroll or a resized column closes it.
            let moved = anchor.frame != .zero && anchor.frame != new
            anchor.frame = new
            if moved, center?.openColumn == id {
                center?.dismiss()
            }
        }
        .onAppear { center?.register(column.id) }
        .onDisappear { center?.unregister(column.id) }
        .onChange(of: center?.pendingOpen) { _, requested in
            guard requested == column.id else { return }
            center?.clearRequest()
            open(fromKeyboard: false)
        }
        .onChange(of: center?.focusRequest) { _, request in
            if request?.target == .button(column.id) {
                isFocused = true
            }
        }
        .onChange(of: showsPopover) { _, shown in
            if !shown, popoverFromKeyboard {
                popoverFromKeyboard = false
                isFocused = true
            }
        }
        .popover(isPresented: $showsPopover, arrowEdge: .top) {
            menu { showsPopover = false }
        }
        .accessibilityLabel("Sort and filter \(column.title)\(isFiltered ? " (filtered)" : "")")
        .accessibilityHint("Opens the column's sort and filter menu")
    }

    private var fill: Color {
        if isFiltered {
            return DesignTokens.Colors.accent
        }
        return isOpen ? DesignTokens.Colors.surfaceActive : DesignTokens.Colors.surfaceRaised
    }

    private var glyphColor: Color {
        if isFiltered {
            return DesignTokens.Colors.textOnAccent
        }
        return isOpen ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
    }

    private func toggle() {
        if isOpen {
            showsPopover = false
            center?.dismiss()
        } else {
            open()
        }
    }

    /// Opens the menu in the host (or, with none, as a system popover). `fromKeyboard`: the button had focus, so
    /// the keyboard comes back to it on close; otherwise it goes to the table.
    func open(fromKeyboard: Bool? = nil) {
        let fromKeyboard = fromKeyboard ?? isFocused
        guard let center else {
            popoverFromKeyboard = fromKeyboard
            showsPopover = true
            return
        }
        let button = anchor.frame
        let cell = columnAnchor?.frame ?? button
        center.present(TableHeaderMenuCenter.Presentation(
            columnID: column.id, button: button, column: cell, tableLeadingEdge: tableLeadingEdge,
            content: AnyView(menu { [center] in center.dismiss() }.environment(\.colorScheme, colorScheme)),
            returnFocus: fromKeyboard ? .button(column.id) : .table
        ))
    }

    private func menu(close: @escaping @MainActor () -> Void) -> some View {
        let onSort = onSort
        let onApply = onApply
        return TableHeaderMenu(
            state: TableHeaderMenuState(
                column: column, filters: filters, canSort: sort != nil, canFilter: canFilter
            ),
            sort: sort ?? TableHeaderSort.none,
            tableFilters: filters,
            values: values,
            onAction: { action in
                switch action {
                case .none: return
                case let .sort(ascending): onSort(ascending)
                case let .apply(filters): onApply(filters)
                }
                close()
            },
            onClose: close
        )
    }
}
