// SectionGridHeader — `SectionGrid`'s column headers in the D-102 look, as `DataGridHeaderCell` draws them: the
// title in small semibold accent, a chevron after the sorted column's title, no fill and no rule. A click on the title
// area sorts by the column; the trailing 6 pt strip resizes it (double-click resets). Each cell has a trailing slot
// for the D-106 header menu (`headerAccessory`, the contract in the header-menu spec): the button sits after the title
// area, inside the trailing padding the 6 pt grip covers, so the two never overlap; a click on the button opens the
// menu, a click anywhere else in the title area still sorts.
//
// Hover is per header cell and lives in `SectionGridHeaderHover`, read only by the header cells, so moving the pointer
// along the header never re-evaluates the grid or a row.

import Observation
import SwiftUI

/// Which header cell the pointer is over: one observed flag per column, each read only by its own header cell, so a
/// hover re-evaluates the cell it enters and the one it leaves, nothing else.
@MainActor
final class SectionGridHeaderHover {
    @MainActor
    @Observable
    final class Flag {
        fileprivate(set) var isHovered = false
    }

    private var flags: [String: Flag] = [:]

    /// The flag of `column`, made on first use (writing the dictionary invalidates nothing).
    func flag(_ column: String) -> Flag {
        if let flag = flags[column] {
            return flag
        }
        let flag = Flag()
        flags[column] = flag
        return flag
    }

    func pointer(_ inside: Bool, over column: String) {
        let flag = flag(column)
        if flag.isHovered != inside {
            flag.isHovered = inside
        }
    }
}

struct SectionGridHeaderCell: View {
    let columnID: String
    let title: String
    let width: CGFloat
    let alignment: SectionGridAlignment
    let isSortable: Bool
    /// `true` ascending, `false` descending, `nil` when this column is not the sorted one.
    let sortedAscending: Bool?
    let hover: SectionGridHeaderHover
    let hoverFlag: SectionGridHeaderHover.Flag
    let accessory: ((_ columnID: String, _ isHeaderHovered: Bool) -> AnyView)?
    var onSort: () -> Void
    var onResize: (CGFloat) -> Void
    var onResetWidth: () -> Void
    @State private var dragStart: CGFloat?
    @State private var hoveringGrip = false
    @Environment(\.colorScheme) private var colorScheme

    private typealias Look = DesignTokens.Metrics.TableLook

    var body: some View {
        #if DEBUG
            let _ = SectionGridProbe.headerCell() // swiftlint:disable:this redundant_discardable_let
        #endif
        HStack(spacing: DesignTokens.Spacing.sp1) {
            titleArea
            if let accessory {
                // The D-106 menu button sits inside the cell at its trailing edge, so its popover can line up with it.
                accessory(columnID, hoverFlag.isHovered)
            }
        }
        .padding(.leading, DesignTokens.Spacing.sp2 + Look.headerTitleOffset)
        .padding(.trailing, DesignTokens.Spacing.sp2)
        .frame(width: width, height: Look.headerHeight)
        .background(DesignTokens.Colors.surface)
        .onHover { [hover, columnID] in hover.pointer($0, over: columnID) }
        // The menu opens under this cell and, flipped, at its leading edge (D-106).
        .tableHeaderColumnAnchor()
        // Outermost, as in the Data grid: the grip covers the trailing padding, never the menu button before it.
        .overlay(alignment: .trailing) { grip }
    }

    private var titleArea: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if alignment == .numeric {
                Spacer(minLength: 0)
            }
            Text(title)
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.accent)
                .lineLimit(1)
                .truncationMode(.tail)
            if let sortedAscending {
                Image(systemName: sortedAscending ? "chevron.up" : "chevron.down")
                    .font(DesignTokens.Typography.ui(Look.chevronSize, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.accent)
                    .fixedSize()
            }
            if alignment == .leading {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            if isSortable {
                onSort()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(sortedAscending.map { $0 ? "sorted ascending" : "sorted descending" } ?? "")
        .accessibilityHint(isSortable ? "Click to sort" : "")
        .accessibilityAddTraits(isSortable ? [.isHeader, .isButton] : .isHeader)
        .accessibilityAction {
            if isSortable {
                onSort()
            }
        }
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
            .accessibilityLabel("Resize \(title)")
    }
}
