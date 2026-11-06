// TableHeaderMenuFocusReturnTests — D-106: a header menu opened with the pointer gives the keyboard back to its
// section table when it closes (`SectionGridFocus` answers with `.tableHeaderMenuReturnsFocus`), a menu opened from
// the keyboard gives it back to its header button, and a disabled table (the Devices table hidden under a device
// page) takes nothing. Pure: the rule the grid's focus handler applies to each request the center posts.

@testable import FlowUI
import SwiftUI
import Testing

@Suite("Header menus give the keyboard back to the section table")
@MainActor
struct TableHeaderMenuFocusReturnTests {
    private func close(_ target: TableHeaderMenuCenter.FocusReturn, on center: TableHeaderMenuCenter) {
        center.present(TableHeaderMenuCenter.Presentation(
            columnID: "room", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView()),
            returnFocus: target
        ))
        center.dismiss()
    }

    @Test("a pointer-opened menu's close reaches the grid's focus handler; each close is a new request")
    func pointerClose() {
        let center = TableHeaderMenuCenter()
        #expect(!TableHeaderMenuFocusReturn.takesFocus(center.focusRequest, isEnabled: true), "nothing closed yet")
        close(.table, on: center)
        let first = center.focusRequest
        #expect(TableHeaderMenuFocusReturn.takesFocus(first, isEnabled: true))
        close(.table, on: center)
        #expect(center.focusRequest != first, "Apply twice in a row: two changes, so the grid answers both")
        #expect(TableHeaderMenuFocusReturn.takesFocus(center.focusRequest, isEnabled: true))
    }

    @Test("a keyboard-opened menu's close goes to its button, not the grid")
    func keyboardClose() {
        let center = TableHeaderMenuCenter()
        close(.button("room"), on: center)
        #expect(!TableHeaderMenuFocusReturn.takesFocus(center.focusRequest, isEnabled: true))
    }

    @Test("a disabled grid takes nothing back")
    func disabledGrid() {
        let center = TableHeaderMenuCenter()
        close(.table, on: center)
        #expect(!TableHeaderMenuFocusReturn.takesFocus(center.focusRequest, isEnabled: false))
    }

    @Test("the table going away asks for nothing")
    func hostGoing() {
        let center = TableHeaderMenuCenter()
        center.present(TableHeaderMenuCenter.Presentation(
            columnID: "room", button: .zero, column: .zero, tableLeadingEdge: nil, content: AnyView(EmptyView())
        ))
        center.dismiss(restoringFocus: false)
        #expect(!TableHeaderMenuFocusReturn.takesFocus(center.focusRequest, isEnabled: true))
    }
}
