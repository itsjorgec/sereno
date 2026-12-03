// SectionGridRow — one row of `SectionGrid` as its own `Equatable` view, and the closing group's header row. A row's
// inputs are the row value, the column layout, whether it is selected and the section's context value, plus the
// grid's actions object compared by identity; so when the grid's body runs again (a selection, one device's live
// reading, a new sort) SwiftUI skips every row whose inputs did not change. A row reads nothing from a model in its
// body: the cell builders and callbacks come through `SectionGridActions`, which the grid refreshes on each evaluation
// without invalidating anything, so a skipped row never calls a stale closure.

import FlowStore
import SwiftUI

#if canImport(UIKit)
    import UIKit
#endif

/// The grid's per-row behaviour, refreshed by the grid on each evaluation. A plain reference (not observed), so
/// rows compare it by identity and writing it re-evaluates nothing. Not main-actor isolated itself (a view's `@State`
/// makes it), its members are used from views only.
final class SectionGridActions<Row: Identifiable & Equatable> {
    var cells: [String: @MainActor (Row) -> AnyView] = [:]
    var menu: (@MainActor (Row) -> AnyView)?
    /// D-141's "Filter for …" / "Exclude …", read when a cell's menu is drawn.
    var quickFilter: SectionGridQuickFilter<Row>?
    var groupHeaderCell: (@MainActor (String) -> AnyView)?
    var click: @MainActor (SectionGridStop<Row.ID>) -> Void = { _ in }
    var secondaryClick: @MainActor (Row.ID) -> Void = { _ in }
    var open: @MainActor (Row.ID) -> Void = { _ in }
    var toggleGroup: @MainActor () -> Void = {}
    /// Per-row expansion (D-135): the chevron's toggle, what VoiceOver says for a row ("Kitchen sensor") and its
    /// count ("3 devices"), and a nested row's open.
    var toggleRow: @MainActor (Row.ID) -> Void = { _ in }
    var spokenName: (@MainActor (Row) -> String)?
    var spokenCount: (@MainActor (Row) -> String)?
    var openDetail: @MainActor (Row.ID, String) -> Void = { _, _ in }
    /// Kept here so two clicks on one row are seen as a double click across grid evaluations.
    var clicks = SectionGridClickTracker<SectionGridStop<Row.ID>>()

    @MainActor
    func cell(_ column: String, _ row: Row) -> AnyView {
        cells[column]?(row) ?? AnyView(EmptyView())
    }
}

struct SectionGridRow<Row: Identifiable & Equatable>: View, @MainActor Equatable {
    let row: Row
    let columns: [SectionGridColumnLayout]
    let isSelected: Bool
    /// The section's value that every cell may depend on (Credentials: the clock for "Last used").
    let context: AnyHashable
    let actions: SectionGridActions<Row>
    /// Whether the row opens to a nested table (D-135), and whether it is open.
    var disclosure: SectionGridDisclosure = .none

    static func == (lhs: SectionGridRow, rhs: SectionGridRow) -> Bool {
        lhs.isSelected == rhs.isSelected && lhs.disclosure == rhs.disclosure && lhs.actions === rhs.actions
            && lhs.columns == rhs.columns && lhs.context == rhs.context && lhs.row == rhs.row
    }

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        HStack(spacing: 0) {
            ForEach(columns) { column in
                HStack(spacing: 0) {
                    if column.isFirst, disclosure != .none {
                        SectionGridChevron(
                            isExpanded: disclosure == .expanded, isSelected: isSelected,
                            label: (disclosure == .expanded ? "Collapse " : "Expand ")
                                + (actions.spokenName?(row) ?? "")
                        ) { [actions, id = row.id] in actions.toggleRow(id) }
                    }
                    actions.cell(column.id, row)
                }
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .frame(
                    width: column.width, height: DesignTokens.Metrics.TableLook.rowHeight,
                    alignment: column.alignment == .numeric ? .trailing : .leading
                )
                .clipped()
                .dataGridCellChrome(isFirst: column.isFirst, isLast: column.isLast, isSelected: isSelected)
                // The whole cell, padding and blank space included, takes the right-click (D-141 note 2026-12-02);
                // without it only the drawn text would.
                .contentShape(Rectangle())
                // Per cell, so the menu knows its column (D-141); the menu is its own view, so what it reads (the
                // table's filters) ties only the menu to them, never the row.
                .contextMenu {
                    SectionGridCellMenu(row: row, column: column.id, actions: actions)
                }
            }
        }
        .environment(\.sectionGridRowIsSelected, isSelected)
        .contentShape(Rectangle())
        .onTapGesture { [actions, id = row.id] in actions.click(.row(id)) }
        .modifier(SectionGridSecondaryClick { [actions, id = row.id] in actions.secondaryClick(id) })
        .accessibilityElement(children: .combine)
        .modifier(SectionGridRowSpeech(disclosure: disclosure, spoken: spoken) { [actions, id = row.id] in
            actions.toggleRow(id)
        })
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { [actions, id = row.id] in actions.open(id) }
    }

    /// "Kitchen sensor, expanded, 3 devices" for an expandable row (D-135); `nil` keeps the cells' combined text.
    private var spoken: String? {
        guard disclosure != .none, let name = actions.spokenName?(row) else { return nil }
        let state = disclosure == .expanded ? "expanded" : "collapsed"
        let count = actions.spokenCount?(row)
        return [name, state, count].compactMap(\.self).joined(separator: ", ")
    }
}

/// A cell's context menu: D-141's quick filter lines for its column, a divider, then the row's menu as it always was.
struct SectionGridCellMenu<Row: Identifiable & Equatable>: View {
    let row: Row
    let column: String
    let actions: SectionGridActions<Row>

    var body: some View {
        let quick = actions.quickFilter
        let items = quick?.items(row, column: column) ?? []
        if let quick, !items.isEmpty {
            QuickFilterMenu(items: items) { quick.filters.wrappedValue = $0 }
            if actions.menu != nil {
                Divider()
            }
        }
        if let menu = actions.menu {
            menu(row)
        }
    }
}

/// D-141's lines in a context menu: "Filter for …" and "Exclude …", or for a cell that lists several values one
/// "Filter for" submenu with a line per value. `apply` receives the table's filters once a line is chosen.
struct QuickFilterMenu: View {
    let items: [QuickFilterItem]
    let apply: @MainActor ([RowFilter]) -> Void

    var body: some View {
        let lines = Array(items.enumerated())
        let nested = lines.filter { $0.element.submenuTitle != nil }
        ForEach(lines.filter { $0.element.submenuTitle == nil }, id: \.offset) { _, item in
            Button(item.title) { apply(item.filters) }
        }
        if !nested.isEmpty {
            Menu(QuickFilter.submenuTitle) {
                ForEach(nested, id: \.offset) { _, item in
                    Button(item.submenuTitle ?? item.title) { apply(item.filters) }
                }
            }
        }
    }
}

/// Whether a row can open to a nested table (D-135).
enum SectionGridDisclosure: Hashable {
    case none
    case collapsed
    case expanded
}

/// An expandable row's spoken label and its Expand / Collapse action (D-135).
private struct SectionGridRowSpeech: ViewModifier {
    let disclosure: SectionGridDisclosure
    let spoken: String?
    let toggle: @MainActor () -> Void

    func body(content: Content) -> some View {
        if disclosure == .none {
            content
        } else {
            content
                .accessibilityLabel(spoken ?? "")
                .accessibilityAction(named: disclosure == .expanded ? "Collapse" : "Expand", toggle)
        }
    }
}

/// The disclosure chevron before a row's first cell: the group header's (D-84) and an expandable row's (D-135).
struct SectionGridChevron: View {
    let isExpanded: Bool
    let isSelected: Bool
    let label: String
    let toggle: @MainActor () -> Void

    var body: some View {
        Button(action: toggle) {
            Image(systemName: "chevron.right")
                .font(DesignTokens.Typography.ui(DesignTokens.Metrics.TableLook.chevronSize, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                .frame(width: DesignTokens.Metrics.SectionGridLook.disclosureWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The closing group's header row (D-84): a disclosure chevron, then the section's content per column. A click
/// selects it (and toggles it where a click opens rows); the chevron toggles it.
struct SectionGridGroupHeaderRow<Row: Identifiable & Equatable>: View, @MainActor Equatable {
    let title: String
    let count: Int
    let isExpanded: Bool
    let columns: [SectionGridColumnLayout]
    let isSelected: Bool
    let context: AnyHashable
    let actions: SectionGridActions<Row>

    static func == (lhs: SectionGridGroupHeaderRow, rhs: SectionGridGroupHeaderRow) -> Bool {
        lhs.title == rhs.title && lhs.count == rhs.count && lhs.isExpanded == rhs.isExpanded
            && lhs.isSelected == rhs.isSelected && lhs.columns == rhs.columns && lhs.context == rhs.context
            && lhs.actions === rhs.actions
    }

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        HStack(spacing: 0) {
            ForEach(columns) { column in
                HStack(spacing: 0) {
                    if column.isFirst {
                        disclosure
                    }
                    actions.groupHeaderCell?(column.id) ?? AnyView(EmptyView())
                }
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .frame(
                    width: column.width, height: DesignTokens.Metrics.TableLook.rowHeight, alignment: .leading
                )
                .clipped()
                .dataGridCellChrome(isFirst: column.isFirst, isLast: column.isLast, isSelected: isSelected)
            }
        }
        .environment(\.sectionGridRowIsSelected, isSelected)
        .contentShape(Rectangle())
        .onTapGesture { [actions] in actions.click(.groupHeader) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(isExpanded ? "expanded" : "collapsed")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { [actions] in actions.toggleGroup() }
    }

    private var disclosure: some View {
        SectionGridChevron(
            isExpanded: isExpanded, isSelected: isSelected,
            label: isExpanded ? "Collapse \(title)" : "Expand \(title)"
        ) { [actions] in actions.toggleGroup() }
    }
}

/// A row in display order: a row value, the closing group's header, or an open row's nested table (D-135): its title
/// line, its rows, or the one line that stands in when it has none.
enum SectionGridItem<Row: Identifiable>: Identifiable {
    case row(Row, SectionGridDisclosure)
    case groupHeader
    case detailHeader(Row.ID, [SectionGridDetail.Column])
    case detail(Row.ID, SectionGridDetail.Item, [SectionGridDetail.Column])
    case detailEmpty(Row.ID, String)

    var id: SectionGridItemID<Row.ID> {
        switch self {
        case let .row(row, _): .stop(.row(row.id))
        case .groupHeader: .stop(.groupHeader)
        case let .detailHeader(parent, _): .detailHeader(parent)
        case let .detail(parent, item, _): .stop(.detail(parent, item.id))
        case let .detailEmpty(parent, _): .detailEmpty(parent)
        }
    }

    /// The keyboard stop this item is, if it is one (a nested table's title line and empty line are not).
    var stop: SectionGridStop<Row.ID>? {
        if case let .stop(stop) = id {
            return stop
        }
        return nil
    }
}

/// An item's identity in the grid's `ForEach` and `ScrollViewReader`: a keyboard stop or a nested table's non-stop
/// line.
enum SectionGridItemID<ID: Hashable>: Hashable {
    case stop(SectionGridStop<ID>)
    case detailHeader(ID)
    case detailEmpty(ID)
}

/// A secondary click selects the row before its menu opens, as the system table does. On Catalyst a tap recognizer
/// for the secondary button reports it beside the context-menu interaction; the plain-macOS build (tests, previews)
/// has no such click and adds nothing.
struct SectionGridSecondaryClick: ViewModifier {
    let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    func body(content: Content) -> some View {
        #if canImport(UIKit)
            content.gesture(Recognizer(action: action))
        #else
            content
        #endif
    }

    #if canImport(UIKit)
        private struct Recognizer: UIGestureRecognizerRepresentable {
            let action: @MainActor () -> Void

            final class Coordinator: NSObject, UIGestureRecognizerDelegate {
                func gestureRecognizer(
                    _: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
                ) -> Bool {
                    true
                }
            }

            func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator {
                Coordinator()
            }

            func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
                let recognizer = UITapGestureRecognizer()
                recognizer.buttonMaskRequired = .secondary
                recognizer.delegate = context.coordinator
                return recognizer
            }

            func handleUIGestureRecognizerAction(_ recognizer: UITapGestureRecognizer, context _: Context) {
                guard recognizer.state == .ended else { return }
                action()
            }
        }
    #endif
}
