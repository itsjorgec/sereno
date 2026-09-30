import FlowEngine
import FlowUI
import Testing

@Suite("Pill layout map")
struct PillLayoutMapTests {
    let context = TemplateFixtures.context

    private func map(_ source: String, expanded: Int? = nil) -> PillLayoutMap {
        PillLayoutMap(segments: PillSegmenter.segments(of: source, context: context), expandedStart: expanded)
    }

    @Test func pillsBecomeOneCharacter() {
        let source = "A {{ trigger.value }} B {{ now }}"
        let map = map(source)
        #expect(map.displayText(of: source) == "A \u{FFFC} B \u{FFFC}")
        #expect(map.displayLength == 7)
        #expect(map.rawLength == source.utf16.count)
        #expect(map.pills.count == 2)
    }

    @Test func displayToRawAtEveryCaretStop() {
        let source = "A {{ trigger.value }} B"
        let map = map(source)
        // Display: "A ￼ B" → raw stops 0, 1, 2 (pill start), 21 (pill end), 22, 23.
        #expect((0 ... 5).map { map.rawOffset(forDisplay: $0) } == [0, 1, 2, 21, 22, 23])
    }

    @Test func rawToDisplaySnapsInsidePills() {
        let source = "A {{ trigger.value }} B"
        let map = map(source)
        #expect(map.displayOffset(forRaw: 2) == 2)
        #expect(map.displayOffset(forRaw: 10) == 3)
        #expect(map.displayOffset(forRaw: 10, bias: .start) == 2)
        #expect(map.displayOffset(forRaw: 21) == 3)
        #expect(map.displayOffset(forRaw: 23) == 5)
        #expect(map.displayOffset(forRaw: 99) == 5)
    }

    @Test func roundTripsEveryDisplayOffset() {
        let sources = [
            "", "plain", "{{ a }}", "{{a}}{{b}}", "x{{ a }}y{{ b }}z", "🌡️ {{ trigger.value }} 👍🏽",
            "{{ 'x}}' }}{{ oops", "Hi {{ trigger.val",
        ]
        for source in sources {
            let map = map(source)
            for display in 0 ... map.displayLength {
                let raw = map.rawOffset(forDisplay: display)
                #expect(map.displayOffset(forRaw: raw) == display, "\(source) @ \(display)")
            }
        }
    }

    @Test func surrogatePairsBeforeAPill() {
        let source = "👍🏽{{ now }}"
        let map = map(source)
        let emoji = "👍🏽".utf16.count
        #expect(map.displayLength == emoji + 1)
        #expect(map.rawOffset(forDisplay: emoji) == emoji)
        #expect(map.rawOffset(forDisplay: emoji + 1) == source.utf16.count)
        #expect(map.pill(atDisplay: emoji)?.expression == "now")
        #expect(map.pill(atDisplay: 0) == nil)
    }

    @Test func rangesExpandToWholePills() {
        let source = "A {{ trigger.value }} B"
        let map = map(source)
        #expect(map.rawRange(forDisplay: SourceRange(start: 2, end: 3)) == SourceRange(start: 2, end: 21))
        #expect(map.displayRange(forRaw: SourceRange(start: 5, end: 22)) == SourceRange(start: 2, end: 4))
    }

    @Test func expandedPillIsText() {
        let source = "A {{ trigger.value }} B"
        let map = map(source, expanded: 2)
        #expect(map.displayText(of: source) == source)
        #expect(map.pills.isEmpty)
        #expect(map.expandedRun?.raw == SourceRange(start: 2, end: 21))
        #expect(map.rawOffset(forDisplay: 10) == 10)
    }
}

@Suite("Template editor state")
struct TemplateEditorStateTests {
    let context = TemplateFixtures.context

    @Test func startsCollapsedWithTheCaretAtTheEnd() {
        let state = TemplateEditorState(raw: "Hi {{ trigger.value }}", context: context)
        #expect(state.displayText == "Hi \u{FFFC}")
        #expect(state.selection == SourceRange(start: 22, end: 22))
        #expect(state.displaySelection == SourceRange(start: 4, end: 4))
    }

    @Test func typingOpenBracesOpensThePill() {
        var state = TemplateEditorState(raw: "Hi ", context: context)
        state.reconcile(raw: "Hi {{", selection: SourceRange(start: 5, end: 5))
        #expect(state.expandedStart == 3)
        #expect(state.displayText == "Hi {{")
        state.reconcile(raw: "Hi {{ trigger.value }", selection: SourceRange(start: 21, end: 21))
        #expect(state.expandedStart == 3)
        state.reconcile(raw: "Hi {{ trigger.value }}", selection: SourceRange(start: 22, end: 22))
        #expect(state.expandedStart == nil)
        #expect(state.displayText == "Hi \u{FFFC}")
    }

    @Test func movingTheCaretOutCollapses() {
        var state = TemplateEditorState(raw: "", context: context)
        state.reconcile(raw: "{{ now }} tail", selection: SourceRange(start: 2, end: 2))
        #expect(state.expandedStart == 0)
        state.select(SourceRange(start: 12, end: 12))
        #expect(state.expandedStart == nil)
        #expect(state.displayText == "\u{FFFC} tail")
    }

    @Test func backspaceRemovesTheWholePill() {
        // The text view deletes the one attachment character; the raw text loses the whole pill.
        var state = TemplateEditorState(raw: "A {{ now }} B", context: context)
        let map = state.map
        let deleted = map.rawRange(forDisplay: SourceRange(start: 2, end: 3))
        let edit = TemplateEdit(range: deleted, replacement: "", caret: deleted.start)
        state.apply(edit)
        #expect(state.raw == "A  B")
        #expect(state.selection == SourceRange(start: 2, end: 2))
    }

    @Test func caretNeverRestsInsideACollapsedPill() {
        var state = TemplateEditorState(raw: "A {{ now }} B", context: context)
        state.select(SourceRange(start: 5, end: 5))
        #expect(state.selection == SourceRange(start: 2, end: 2))
    }

    @Test func doubleClickExpandsWithTheCaretAfterTheExpression() {
        var state = TemplateEditorState(raw: "A {{ trigger.value }} B", context: context)
        state.expand(pillAt: 2)
        #expect(state.expandedStart == 2)
        #expect(state.selection == SourceRange(start: 18, end: 18))
        #expect(state.displayText == "A {{ trigger.value }} B")
        state.collapse()
        #expect(state.displayText == "A \u{FFFC} B")
    }

    @Test func externalReplaceCollapses() {
        var state = TemplateEditorState(raw: "{{", context: context)
        state.reconcile(raw: "{{ n", selection: SourceRange(start: 4, end: 4))
        state.replaceAll(with: "{{ now }}")
        #expect(state.expandedStart == nil)
        #expect(state.displayText == "\u{FFFC}")
    }

    @Test func insertingAPathAddsBracesOutsideAnExpression() {
        var state = TemplateEditorState(raw: "Temp: ", context: context)
        let edit = state.insertion(of: "weather.body.main.temp")
        #expect(edit.replacement == "{{ weather.body.main.temp }}")
        state.apply(edit)
        #expect(state.raw == "Temp: {{ weather.body.main.temp }}")
        #expect(state.expandedStart == nil)
    }

    @Test func insertingAPathInsideAnOpenExpressionAddsOnlyThePath() {
        var state = TemplateEditorState(raw: "", context: context)
        state.reconcile(raw: "{{ ", selection: SourceRange(start: 3, end: 3))
        let edit = state.insertion(of: "now")
        #expect(edit.replacement == "now")
        state.apply(edit)
        #expect(state.raw == "{{ now")
        #expect(state.expandedStart == 0)
    }

    @Test func syntaxErrorsAreReported() {
        let state = TemplateEditorState(raw: "{{ trigger | nope }}", context: context)
        #expect(state.hasSyntaxError)
        #expect(!TemplateEditorState(raw: "{{ nobody }}", context: context).hasSyntaxError)
    }

    @Test func contextChangesRestyle() {
        var state = TemplateEditorState(raw: "{{ fresh.value }}", context: context)
        #expect(state.map.pills.first?.state == .unknown)
        var updated = context
        updated.scope.upstream.insert("fresh")
        state.setContext(updated)
        #expect(state.map.pills.first?.state == .resolved)
    }
}
