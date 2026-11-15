// AppMenu — the shared shell of the app's own popover menus (D-106 header menus, D-123 panel card menu): the surface
// (`surfaceRaised`, `r.panel` corners, `border` hairline, the popover shadow) and the host that draws an open menu
// above everything it encloses.
//
// The host is the column header menus' (`TableHeaderMenuCenter` and `.tableHeaderMenuHost(_:)` in
// `TableFilter/TableHeaderMenuButton.swift`), reused, not forked: one open menu per host, placed by
// `TableHeaderMenuPlacement` (trailing edge on its button's trailing edge, extending left; flipped only when there is
// no room), closed by a click outside it, by the host's frame changing (a window resize) and by its button moving (a
// scroll). A menu that is not a column's presents with its own id in `columnID` and its button's frame as both the
// button and the "column". Rows are `TableMenuRow` and dividers `TableMenuSeparator` (`TableHeaderMenu.swift`).

import SwiftUI

extension View {
    /// The surface of an app menu: `surfaceRaised` fill, `r.panel` corners, `border` hairline, popover shadow.
    func appMenuSurface() -> some View {
        background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.panel).strokeBorder(DesignTokens.Colors.border)
            }
            .tokenShadow(.popover)
    }

    /// Draws the app menus opened inside this view (the panel card's "…" menu, D-123) in an overlay above it, outside
    /// any scroll view it encloses. It owns its menu center; put it on the view that encloses the scroll view.
    func appMenuHost() -> some View {
        modifier(AppMenuHost())
    }
}

private struct AppMenuHost: ViewModifier {
    @State private var center = TableHeaderMenuCenter()

    func body(content: Content) -> some View {
        content.tableHeaderMenuHost(center)
    }
}
