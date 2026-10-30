// PaletteHighlightTests — D-56: pointer hover and ↑↓ share one highlight.

@testable import FlowUI
import Testing

@MainActor
struct PaletteHighlightTests {
    private func model() -> PaletteModel {
        PaletteModel(mode: .commands, context: PalettePreview.context)
    }

    @Test("hover by item, hover by index and keyboard move land on the same highlight")
    func hoverAndKeyboardAgree() throws {
        let model = model()
        let items = model.items
        try #require(items.count >= 3)
        model.move(2)
        let viaKeyboard = model.highlighted
        model.highlight(index: 0)
        #expect(model.highlighted == 0)
        model.highlight(items[2])
        #expect(model.highlighted == viaKeyboard)
        #expect(model.highlightedItem == items[2])
        model.highlight(index: 1)
        model.move(1)
        #expect(model.highlighted == 2)
    }

    @Test("out-of-range hover is ignored; the last highlight stays")
    func outOfRange() {
        let model = model()
        model.move(1)
        let before = model.highlighted
        model.highlight(index: -1)
        model.highlight(index: model.items.count)
        #expect(model.highlighted == before)
    }
}
