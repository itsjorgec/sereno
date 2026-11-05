// TopLeadingScrollView — a two-axis `ScrollView` whose content is pinned to the top-leading corner, for every
// table-like grid: the Data tab grid, the dashboard table panel and the panel editor's preview grid.
//
// SwiftUI centres scroll content that is smaller than the viewport on an axis. A grid of 25 rows in a tall pane was
// drawn with a blank band above its header and another below its last row (UI pass 2026-11-04). Framing the content
// at least as large as the viewport, aligned `.topLeading`, keeps it at the corner whether it is smaller than, equal
// to or larger than the viewport, and the scroll geometry then reads 0 at rest on both axes.

import SwiftUI

struct TopLeadingScrollView<Content: View>: View {
    /// Called with how far the content is scrolled horizontally (0 at rest, never negative). The Data grid offsets
    /// its frozen `id` column by this amount.
    var onHorizontalScroll: ((CGFloat) -> Void)?
    @ViewBuilder var content: () -> Content
    @State private var viewport: CGSize = .zero

    init(onHorizontalScroll: ((CGFloat) -> Void)? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.onHorizontalScroll = onHorizontalScroll
        self.content = content
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            content()
                .frame(minWidth: viewport.width, minHeight: viewport.height, alignment: .topLeading)
        }
        .onScrollGeometryChange(for: ScrollViewport.Reading.self) { geometry in
            ScrollViewport.Reading(
                minimumContentSize: ScrollViewport.minimumContentSize(
                    container: geometry.containerSize, insets: geometry.contentInsets
                ),
                horizontalScroll: ScrollViewport.horizontalScroll(
                    contentOffsetX: geometry.contentOffset.x, leadingInset: geometry.contentInsets.leading
                )
            )
        } action: { _, reading in
            viewport = reading.minimumContentSize
            onHorizontalScroll?(reading.horizontalScroll)
        }
    }
}

/// The pure part of ``TopLeadingScrollView``.
enum ScrollViewport {
    /// What the scroll view reports on each geometry change.
    struct Reading: Equatable {
        var minimumContentSize: CGSize
        var horizontalScroll: CGFloat
    }

    /// The container less its content insets, never negative, so content framed at this size fills the viewport
    /// exactly and scrolls only when it is really larger.
    static func minimumContentSize(container: CGSize, insets: EdgeInsets) -> CGSize {
        CGSize(
            width: max(0, container.width - insets.leading - insets.trailing),
            height: max(0, container.height - insets.top - insets.bottom)
        )
    }

    /// How far the content has scrolled past its leading edge. At rest the offset is minus the leading inset, so
    /// this is 0; an overscroll bounce to the leading side never yields a negative value.
    static func horizontalScroll(contentOffsetX: CGFloat, leadingInset: CGFloat) -> CGFloat {
        max(0, contentOffsetX + leadingInset)
    }
}
