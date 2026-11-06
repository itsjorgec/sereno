// SectionGridRow — one row of `SectionGrid` as its own `Equatable` view, and the closing group's header row. A row's
// inputs are the row value, the column layout, whether it is selected and the section's context value, plus the
// grid's actions object compared by identity; so when the grid's body runs again (a selection, one device's live
// reading, a new sort) SwiftUI skips every row whose inputs did not change. A row reads nothing from a model in its
// body: the cell builders and callbacks come through `SectionGridActions`, which the grid refreshes on each evaluation
// without invalidating anything, so a skipped row never calls a stale closure.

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
    var groupHeaderCell: (@MainActor (String) -> AnyView)?
    var click: @MainActor (SectionGridStop<Row.ID>) -> Void = { _ in }
    var secondaryClick: @MainActor (Row.ID) -> Void = { _ in }
    var open: @MainActor (Row.ID) -> Void = { _ in }
    var toggleGroup: @MainActor () -> Void = {}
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

    static func == (lhs: SectionGridRow, rhs: SectionGridRow) -> Bool {
        lhs.isSelected == rhs.isSelected && lhs.actions === rhs.actions && lhs.columns == rhs.columns
            && lhs.context == rhs.context && lhs.row == rhs.row
    }

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.row() // swiftlint:disable:this redundant_discardable_let
        #endif
        HStack(spacing: 0) {
            ForEach(columns) { column in
                actions.cell(column.id, row)
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .frame(
                        width: column.width, height: DesignTokens.Metrics.TableLook.rowHeight,
                        alignment: column.alignment == .numeric ? .trailing : .leading
                    )
                    .clipped()
                    .dataGridCellChrome(isFirst: column.isFirst, isLast: column.isLast, isSelected: isSelected)
            }
        }
        .environment(\.sectionGridRowIsSelected, isSelected)
        .contentShape(Rectangle())
        .onTapGesture { [actions, id = row.id] in actions.click(.row(id)) }
        .modifier(SectionGridSecondaryClick { [actions, id = row.id] in actions.secondaryClick(id) })
        .contextMenu {
            if let menu = actions.menu {
                menu(row)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { [actions, id = row.id] in actions.open(id) }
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
        Button { [actions] in actions.toggleGroup() } label: {
            Image(systemName: "chevron.right")
                .font(DesignTokens.Typography.ui(DesignTokens.Metrics.TableLook.chevronSize, weight: .semibold))
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(isSelected ? DesignTokens.Colors.textOnAccent : DesignTokens.Colors.textTertiary)
                .frame(width: DesignTokens.Metrics.SectionGridLook.disclosureWidth)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded ? "Collapse \(title)" : "Expand \(title)")
    }
}

/// A row in display order: a row value, or the closing group's header.
enum SectionGridItem<Row: Identifiable>: Identifiable {
    case row(Row)
    case groupHeader

    var id: SectionGridStop<Row.ID> {
        switch self {
        case let .row(row): .row(row.id)
        case .groupHeader: .groupHeader
        }
    }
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
