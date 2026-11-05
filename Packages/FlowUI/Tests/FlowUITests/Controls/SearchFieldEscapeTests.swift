@testable import FlowUI
import SwiftUI
import Testing

struct SearchFieldEscapeTests {
    @Test("⎋ with text clears it")
    func clearsText() {
        #expect(SearchFieldEscape.action(for: "porch") == .clear)
        #expect(SearchFieldEscape.action(for: " ") == .clear)
    }

    @Test("⎋ on an empty field leaves it")
    func leavesWhenEmpty() {
        #expect(SearchFieldEscape.action(for: "") == .leave)
    }

    @Test("no escape action is set by default; .escapeAction sets one")
    @MainActor
    func environmentDefault() {
        #expect(EnvironmentValues().escapeAction == nil)
        var values = EnvironmentValues()
        var ran = false
        values.escapeAction = { ran = true }
        values.escapeAction?()
        #expect(ran)
    }
}
