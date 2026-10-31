// SQLAutocompleteLayoutTests — the SQL popover's rows area has a fixed height from the item count, so measuring the
// popover never depends on what the lazy list has realized (the panel editor sheet's collapsed strip).

import CoreGraphics
@testable import FlowUI
import Testing

@Suite("SQL autocomplete layout")
@MainActor
struct SQLAutocompleteLayoutTests {
    private let row = DesignTokens.Metrics.rowHeight
    private let padding = 2 * DesignTokens.Spacing.sp1

    @Test("no items leaves only the list padding")
    func empty() {
        #expect(SQLAutocompleteView.listHeight(itemCount: 0) == padding)
    }

    @Test("one item is one row plus padding")
    func one() {
        #expect(SQLAutocompleteView.listHeight(itemCount: 1) == row + padding)
    }

    @Test("ten items fill the visible maximum")
    func ten() {
        #expect(SQLAutocompleteView.listHeight(itemCount: 10) == 10 * row + padding)
        #expect(SQLAutocompleteView.listHeight(itemCount: 10) == ReferenceAutocompleteView.maxListHeight)
    }

    @Test("past ten items the height stays at the maximum and the list scrolls")
    func hundred() {
        #expect(SQLAutocompleteView.listHeight(itemCount: 100) == ReferenceAutocompleteView.maxListHeight)
    }

    @Test("the model's items drive the height: SELECT with no FROM offers more than ten columns, capped")
    func fromModel() {
        let model = SQLAutocompleteModel(schema: DataPreview.schema)
        model.update(text: "SELECT ", caret: 7)
        #expect(model.isOpen)
        #expect(!model.items.isEmpty)
        let expected = CGFloat(min(model.items.count, 10)) * row + padding
        #expect(SQLAutocompleteView.listHeight(itemCount: model.items.count) == expected)
    }
}
