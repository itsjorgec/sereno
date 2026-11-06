// TableHeaderMenuPlacement — where a header menu opens (D-106, the owner's correction 2): its trailing edge lines up
// with the trailing edge of the header's menu button and it extends to the left, under its own column and the ones
// before it. Only when that would cross the table's leading edge (or the window's, when the table names none) does it
// flip: its leading edge lines up with the column's leading edge and it extends to the right. Its top always sits just
// under the header cell, so it never covers its own header; it is kept inside the window sideways, and downwards by
// shrinking its value list to the room left (`listHeight`), down to `minListHeight` (three rows). Below that (a host
// shorter than about the menu's fixed part plus three rows; the app's minimum window leaves more) the list keeps three
// rows and the menu's foot runs past the host's bottom edge rather than over the header. Pure and tested.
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

    /// Trailing-aligned where there is room between the table's leading edge and the button, else flipped (the
    /// flipped menu starts at the column's leading edge, which `origin` takes from the column's frame).
    static func alignment(buttonMaxX: CGFloat, tableMinX: CGFloat, menuWidth: CGFloat) -> Alignment {
        buttonMaxX - menuWidth >= tableMinX ? .trailing : .leading
    }

    /// The menu's top-leading corner in the space of `bounds` (the window, or the host that draws the menu):
    /// aligned per ``alignment(buttonMaxX:tableMinX:menuWidth:)``, `gap` under the header cell whatever the menu's
    /// height (it never moves up over its header; `listHeight` makes it fit below), kept inside `bounds` sideways.
    static func origin(
        button: CGRect, column: CGRect, tableMinX: CGFloat?, menu: CGSize, bounds: CGRect,
        gap: CGFloat = DesignTokens.Metrics.HeaderMenu.gap
    ) -> CGPoint {
        let side = alignment(buttonMaxX: button.maxX, tableMinX: tableMinX ?? bounds.minX, menuWidth: menu.width)
        var x = side == .trailing ? button.maxX - menu.width : column.minX
        x = min(x, bounds.maxX - menu.width)
        x = max(x, bounds.minX)
        return CGPoint(x: x, y: max(button.maxY, column.maxY) + gap)
    }

    /// The room for the menu below its top edge `top`, inside `bounds`, keeping `gap` from the bottom edge.
    static func availableHeight(top: CGFloat, bounds: CGRect, gap: CGFloat = DesignTokens.Metrics.HeaderMenu.gap)
        -> CGFloat
    {
        max(0, bounds.maxY - top - gap)
    }

    /// The value list's height: its usual `preferred` height where the menu fits in `available`, else what is left
    /// after the menu's fixed part (`chrome`: everything but the list), never below `minimum` (the list scrolls).
    /// Without a measured menu (`chrome` 0) or a limit (`available` nil, the system popover) it is `preferred`.
    static func listHeight(
        available: CGFloat?, chrome: CGFloat,
        preferred: CGFloat = DesignTokens.Metrics.HeaderMenu.listHeight,
        minimum: CGFloat = DesignTokens.Metrics.HeaderMenu.minListHeight
    ) -> CGFloat {
        guard let available, chrome > 0 else { return preferred }
        return min(preferred, max(minimum, available - chrome))
    }
}

extension EnvironmentValues {
    /// The leading edge, in global coordinates, of the table whose header menus open here; `nil` uses the window.
    /// A table with header menus sets it (the section grid, D-106); the menu never extends past it to the left.
    @Entry var tableLeadingEdge: CGFloat?
    /// The room below a header menu's top edge inside its host (set by the host's overlay); `nil` outside a host.
    @Entry var tableHeaderMenuAvailableHeight: CGFloat?
}
