// ScrollViewportTests — the minimum content size that pins the Data grid, table panel and preview grid content
// top-leading (UI pass 2026-11-04: a small result was centred in the card body and in the Data tab), and the
// horizontal scroll that offsets the Data grid's frozen `id` column.

@testable import FlowUI
import SwiftUI
import Testing

@Suite("Scroll viewport")
struct ScrollViewportTests {
    @Test("without insets the minimum content size is the container")
    func noInsets() {
        let size = ScrollViewport.minimumContentSize(container: CGSize(width: 215, height: 330), insets: EdgeInsets())
        #expect(size == CGSize(width: 215, height: 330))
    }

    @Test("insets are taken off each axis")
    func insets() {
        let size = ScrollViewport.minimumContentSize(
            container: CGSize(width: 1345, height: 300),
            insets: EdgeInsets(top: 10, leading: 4, bottom: 6, trailing: 8)
        )
        #expect(size == CGSize(width: 1333, height: 284))
    }

    @Test("a zero or over-inset container never gives a negative size")
    func neverNegative() {
        #expect(ScrollViewport.minimumContentSize(container: .zero, insets: EdgeInsets()) == .zero)
        let size = ScrollViewport.minimumContentSize(
            container: CGSize(width: 10, height: 10),
            insets: EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        )
        #expect(size == .zero)
    }

    @Test("at rest the horizontal scroll is zero, with or without a leading inset")
    func horizontalAtRest() {
        #expect(ScrollViewport.horizontalScroll(contentOffsetX: 0, leadingInset: 0) == 0)
        #expect(ScrollViewport.horizontalScroll(contentOffsetX: -12, leadingInset: 12) == 0)
    }

    @Test("scrolling right reports the distance past the leading edge")
    func horizontalScrolled() {
        #expect(ScrollViewport.horizontalScroll(contentOffsetX: 40, leadingInset: 0) == 40)
        #expect(ScrollViewport.horizontalScroll(contentOffsetX: 28, leadingInset: 12) == 40)
    }

    @Test("a leading overscroll bounce never gives a negative scroll")
    func horizontalBounce() {
        #expect(ScrollViewport.horizontalScroll(contentOffsetX: -30, leadingInset: 0) == 0)
    }
}
