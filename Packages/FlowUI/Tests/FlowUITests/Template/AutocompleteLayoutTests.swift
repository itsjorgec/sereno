@testable import FlowUI
import Foundation
import Testing

struct AutocompleteLayoutTests {
    @Test func rowsShownCapAtTen() {
        #expect(AutocompleteLayout.visibleRows(itemCount: 0) == 0)
        #expect(AutocompleteLayout.visibleRows(itemCount: 4) == 4)
        #expect(AutocompleteLayout.visibleRows(itemCount: 10) == 10)
        #expect(AutocompleteLayout.visibleRows(itemCount: 37) == 10)
        #expect(AutocompleteLayout.listHeight(itemCount: 37, rowHeight: 28, padding: 4) == 288)
        #expect(AutocompleteLayout.listHeight(itemCount: 3, rowHeight: 28, padding: 4) == 92)
    }

    @Test func widthIs420ByDefaultAndShrinksWithWindow() {
        #expect(AutocompleteLayout.defaultWidth == 420)
        #expect(AutocompleteLayout.widthRange.upperBound == 520)
        #expect(AutocompleteLayout.width(windowWidth: 1200) == 420)
        #expect(AutocompleteLayout.width(windowWidth: 400) == 384)
    }

    @Test func staysBelowWhenItFits() {
        #expect(!AutocompleteLayout.placesAbove(caretMinY: 100, caretMaxY: 118, height: 300, windowHeight: 800))
        #expect(AutocompleteLayout.originY(caretMinY: 100, caretMaxY: 118, height: 300, windowHeight: 800) == 122)
    }

    @Test func flipsAboveWhenNoRoomBelow() {
        #expect(AutocompleteLayout.placesAbove(caretMinY: 600, caretMaxY: 618, height: 300, windowHeight: 700))
        #expect(AutocompleteLayout.originY(caretMinY: 600, caretMaxY: 618, height: 300, windowHeight: 700) == 296)
    }

    @Test func picksTheRoomierSideWhenNeitherFits() {
        #expect(AutocompleteLayout.placesAbove(caretMinY: 400, caretMaxY: 418, height: 600, windowHeight: 600))
        let y = AutocompleteLayout.originY(caretMinY: 400, caretMaxY: 418, height: 600, windowHeight: 600)
        #expect(y == 8)
    }
}
