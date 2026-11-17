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

    @Test("a lone ↩ in a single-line editor with the list closed is the only key onReturn takes (D-138)")
    func loneReturnOnly() {
        #expect(TemplateEditorController.takesReturn(
            text: "\n", isMultiline: false, isAutocompleteOpen: false, hasModifier: false
        ))
        #expect(!TemplateEditorController.takesReturn(
            text: "\n", isMultiline: false, isAutocompleteOpen: false, hasModifier: true
        ), "⇧↩ keeps its meaning")
        #expect(!TemplateEditorController.takesReturn(
            text: "\n", isMultiline: false, isAutocompleteOpen: true, hasModifier: false
        ), "↩ accepts the open list's row")
        #expect(!TemplateEditorController.takesReturn(
            text: "\n", isMultiline: true, isAutocompleteOpen: false, hasModifier: false
        ), "a multi-line editor inserts a newline")
        #expect(!TemplateEditorController.takesReturn(
            text: "a\nb", isMultiline: false, isAutocompleteOpen: false, hasModifier: false
        ), "a paste is not a key")
    }

    @Test("onReturn runs only when set and only for the lone ↩")
    func handleReturnRunsTheHandler() {
        let controller = TemplateEditorController()
        #expect(!controller.handleReturn(text: "\n", isMultiline: false, isAutocompleteOpen: false, hasModifier: false))
        var count = 0
        controller.onReturn = { count += 1 }
        #expect(controller.handleReturn(text: "\n", isMultiline: false, isAutocompleteOpen: false, hasModifier: false))
        #expect(!controller.handleReturn(text: "\n", isMultiline: false, isAutocompleteOpen: true, hasModifier: false))
        #expect(!controller.handleReturn(text: "\n", isMultiline: false, isAutocompleteOpen: false, hasModifier: true))
        #expect(count == 1)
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
