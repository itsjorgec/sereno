// ScrollViewportTests — the minimum content size that pins table panel and preview grid content top-leading
// (UI pass 2026-11-04: a small result was centred in the card body).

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
}
