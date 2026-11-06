// DataGridLook — the parts of the system `Table` look (the Devices table, D-102) that the hand-made Data grid and
// the dashboard table panel draw around each cell: the leading inset before the first column, the inset light row
// separator, the rounded selection highlight and the frozen column's backing. One modifier, so the two grids cannot
// drift apart. Values are `DesignTokens.Metrics.TableLook`.

import SwiftUI

/// Wraps one header or row cell. `isFirst` / `isLast` place the row's insets and the selection's rounded ends; a
/// frozen cell is opaque so the columns scrolling under it are hidden, and shows its trailing edge only while the
/// grid is scrolled sideways (at rest the grid has no column lines, as the system table).
struct DataGridCellChrome: ViewModifier {
    var isFirst: Bool
    var isLast: Bool
    var isSelected = false
    var isFrozen = false
    var showsFrozenEdge = false
    /// Rows draw a separator under them; the header draws none (the system table's header has no rule).
    var showsSeparator = true

    private typealias Look = DesignTokens.Metrics.TableLook

    func body(content: Content) -> some View {
        content
            .padding(.leading, isFirst ? Look.leadingInset - DesignTokens.Spacing.sp2 : 0)
            .padding(.trailing, isLast ? Look.rowInset : 0)
            .background { selection }
            .background(isFrozen ? DesignTokens.Colors.surface : .clear)
            .overlay(alignment: .bottom) {
                if showsSeparator {
                    DesignTokens.Colors.border
                        .frame(height: DesignTokens.Metrics.hairline)
                        .padding(.leading, isFirst ? Look.separatorInset : 0)
                        .padding(.trailing, isLast ? Look.rowInset : 0)
                }
            }
            .overlay(alignment: .trailing) {
                if isFrozen, showsFrozenEdge {
                    DesignTokens.Colors.border.frame(width: DesignTokens.Metrics.hairline)
                }
            }
    }

    @ViewBuilder
    private var selection: some View {
        if isSelected {
            let radius = DesignTokens.Radius.control
            UnevenRoundedRectangle(
                topLeadingRadius: isFirst ? radius : 0,
                bottomLeadingRadius: isFirst ? radius : 0,
                bottomTrailingRadius: isLast ? radius : 0,
                topTrailingRadius: isLast ? radius : 0
            )
            .fill(DesignTokens.Colors.accent)
            .padding(.leading, isFirst ? Look.rowInset : 0)
            .padding(.trailing, isLast ? Look.rowInset : 0)
        }
    }
}

extension View {
    /// The system table's chrome around a grid cell (D-102); see `DataGridCellChrome`.
    func dataGridCellChrome(
        isFirst: Bool, isLast: Bool, isSelected: Bool = false, isFrozen: Bool = false,
        showsFrozenEdge: Bool = false, showsSeparator: Bool = true
    ) -> some View {
        modifier(DataGridCellChrome(
            isFirst: isFirst, isLast: isLast, isSelected: isSelected, isFrozen: isFrozen,
            showsFrozenEdge: showsFrozenEdge, showsSeparator: showsSeparator
        ))
    }
}
