import FlowEngine
@testable import FlowUI
import Testing

@MainActor
@Suite("Template editor controller")
struct TemplateEditorControllerTests {
    @Test func insertNeedsAnAttachedEditor() {
        let controller = TemplateEditorController()
        #expect(!controller.insert(path: "now"))
        var inserted: [String] = []
        controller.insertHandler = { inserted.append($0) }
        #expect(controller.insert(path: "trigger.value"))
        #expect(inserted == ["trigger.value"])
    }

    @Test func focusTracksTheLastFocusedEditor() {
        let first = TemplateEditorController()
        let second = TemplateEditorController()
        first.didChangeFocus(true)
        #expect(TemplateEditorController.focused === first)
        second.didChangeFocus(true)
        first.didChangeFocus(false)
        #expect(TemplateEditorController.focused === second)
        #expect(!first.isFocused)
        second.didChangeFocus(false)
        #expect(TemplateEditorController.focused == nil)
    }
}

@Suite("Template region")
struct TemplateRegionTests {
    @Test func findsTheOpenDelimiterBeforeTheCaret() {
        #expect(TemplateRegion.openDelimiter(in: "a {{ b", caret: 6) == 2)
        #expect(TemplateRegion.openDelimiter(in: "a {{ b }} c", caret: 11) == nil)
        #expect(TemplateRegion.openDelimiter(in: "{{ a }} {{ b", caret: 12) == 8)
        #expect(TemplateRegion.openDelimiter(in: "{{ a }}", caret: 4) == 0)
        #expect(TemplateRegion.openDelimiter(in: "", caret: 0) == nil)
        #expect(TemplateRegion.openDelimiter(in: "{", caret: 5) == nil)
    }

    @Test func editsApplyInUTF16() {
        let edit = TemplateEdit(range: SourceRange(start: 2, end: 2), replacement: "{{ now }}", caret: 11)
        #expect(edit.applied(to: "👍x") == "👍{{ now }}x")
        let clamped = TemplateEdit(range: SourceRange(start: 5, end: 99), replacement: "!", caret: 1)
        #expect(clamped.applied(to: "ab") == "ab!")
    }
}
