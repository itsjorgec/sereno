// TableHeaderMenuPlacement — where a header menu opens (D-106, the owner's correction 2): its trailing edge lines up
// with the trailing edge of the header's menu button and it extends to the left, under its own column and the ones
// before it. Only when that would cross the table's leading edge (or the window's, when the table names none) does it
// flip: its leading edge lines up with the column's leading edge and it extends to the right. Its top sits just under
// the header cell, so it never covers its own header, and it is kept inside the window. Pure and tested.
//
// `\.tableLeadingEdge` is the table's leading edge in global coordinates, set by the table that hosts header menus
// (the Data grid leaves it unset: its leading edge is the pane's); `nil` means "use the window".

import CoreGraphics
import SwiftUI

enum TableHeaderMenuPlacement {
    enum Alignment: Equatable {
        /// The menu's trailing edge on the button's trailing edge; it extends left.
        case trailing
        /// The menu's leading edge on the column's leading edge; it extends right.
        case leading
    }

    /// Trailing-aligned where there is room between the table's leading edge and the button, else flipped.
    static func alignment(
        buttonMaxX: CGFloat, columnMinX: CGFloat, tableMinX: CGFloat, menuWidth: CGFloat
    ) -> Alignment {
        _ = columnMinX
        return buttonMaxX - menuWidth >= tableMinX ? .trailing : .leading
    }

    /// The menu's top-leading corner in the space of `bounds` (the window, or the host that draws the menu):
    /// aligned per ``alignment(buttonMaxX:columnMinX:tableMinX:menuWidth:)``, `gap` under the header cell, then
    /// kept inside `bounds` (a menu taller than the room left below the header moves up only as far as `bounds`
    /// allows).
    static func origin(
        button: CGRect, column: CGRect, tableMinX: CGFloat?, menu: CGSize, bounds: CGRect,
        gap: CGFloat = DesignTokens.Metrics.HeaderMenu.gap
    ) -> CGPoint {
        let side = alignment(
            buttonMaxX: button.maxX, columnMinX: column.minX, tableMinX: tableMinX ?? bounds.minX,
            menuWidth: menu.width
        )
        var x = side == .trailing ? button.maxX - menu.width : column.minX
        x = min(x, bounds.maxX - menu.width)
        x = max(x, bounds.minX)
        var y = max(button.maxY, column.maxY) + gap
        if y + menu.height > bounds.maxY {
            y = max(bounds.minY, bounds.maxY - menu.height)
        }
        return CGPoint(x: x, y: y)
    }
}

extension EnvironmentValues {
    /// The leading edge, in global coordinates, of the table whose header menus open here; `nil` uses the window.
    /// A table with header menus sets it (the section grid, D-106); the menu never extends past it to the left.
    @Entry var tableLeadingEdge: CGFloat?
}
