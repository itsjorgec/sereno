// SectionGridFocus — `SectionGrid`'s keyboard focus and key handling, in a modifier of its own so a focus change
// (a click into the search field, a header menu taking the keys with its search field, D-106) re-evaluates this
// modifier, not the grid's body and its header cells. The grid asks for focus through `SectionGridFocusRequest`
// (a click on a row), a reference it writes without reading.

import Observation
import SwiftUI

/// The grid's request for keyboard focus: `request()` bumps a token the focus modifier follows.
@MainActor
@Observable
final class SectionGridFocusRequest {
    fileprivate(set) var token = 0

    func request() {
        token &+= 1
    }
}

struct SectionGridFocus: ViewModifier {
    let isEnabled: Bool
    let request: SectionGridFocusRequest
    let onKey: (KeyPress) -> KeyPress.Result
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable(isEnabled)
            .focusEffectDisabled()
            .focused($focused)
            // A header menu opened with the pointer gives the keyboard back here when it closes (D-106).
            .tableHeaderMenuReturnsFocus($focused, isEnabled: isEnabled)
            .onKeyPress(phases: .down, action: onKey)
            .onChange(of: request.token) { focused = true }
    }
}
