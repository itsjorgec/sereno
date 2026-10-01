import FlowEngine
import FlowUI
import Testing

/// The template editor's key path without UIKit: `TemplateEditorState` + `AutocompleteModel` driven exactly as
/// `TemplateTextView` drives them (typing reconciles, then the popover updates; a routed key's edit is applied,
/// then the popover updates).
@MainActor
private final class EditorHarness {
    var state = TemplateEditorState(raw: "", context: TemplateFixtures.context)
    let autocomplete = AutocompleteModel(context: TemplateFixtures.context)

    var isEditingPill: Bool {
        state.expandedStart != nil
    }

    /// Types `text` at the caret, one character at a time (`textViewDidChange`).
    func type(_ text: String) {
        for character in text {
            let caret = state.selection.start
            let edit = TemplateEdit(
                range: SourceRange(start: caret, end: caret),
                replacement: String(character),
                caret: caret + String(character).utf16.count
            )
            state.reconcile(
                raw: edit.applied(to: state.raw),
                selection: SourceRange(start: edit.caret, end: edit.caret)
            )
            updateAutocomplete()
        }
    }

    /// A key press (`pressesBegan`): routed, its outcome applied; returns the outcome.
    @discardableResult
    func press(_ key: TemplateKey) -> TemplateKeyOutcome {
        guard TemplateKeyRouter.claims(key, autocomplete: autocomplete, isEditingPill: isEditingPill) else {
            return .passThrough
        }
        let outcome = TemplateKeyRouter.route(key, autocomplete: autocomplete, isEditingPill: isEditingPill)
        switch outcome {
        case let .edit(edit):
            state.apply(edit)
            updateAutocomplete()
        case .collapsePill:
            state.collapse()
        case .handled, .passThrough:
            break
        }
        return outcome
    }

    private func updateAutocomplete() {
        let selection = state.selection
        if isEditingPill, selection.start == selection.end {
            autocomplete.update(text: state.raw, caret: selection.start)
        } else {
            autocomplete.close()
        }
    }

    var labels: [String] {
        autocomplete.items.map(\.label)
    }
}

@MainActor
@Suite("Template key router")
struct TemplateKeyRouterTests {
    /// The user's report (task 6.14d): `{{` → `wea` → ↓ → → → ↓ → ← → ↩. Every key stays live after → and the
    /// popover shows the level the model is on.
    @Test func drillInKeepsEveryKeyLive() throws {
        let editor = EditorHarness()
        editor.type("{{")
        #expect(editor.autocomplete.isOpen)
        editor.type("wea")
        #expect(editor.labels.first == "weather")
        let rootCount = editor.labels.count

        #expect(editor.press(.down) == .handled)
        #expect(editor.autocomplete.selectedIndex == (rootCount > 1 ? 1 : 0))
        editor.press(.up)
        #expect(editor.autocomplete.selectedItem?.label == "weather")

        // → takes the same path as ↓: claimed, consumed, one model call.
        let drill = editor.press(.right)
        #expect(drill.consumesKey)
        #expect(editor.state.raw == "{{ weather.")
        #expect(editor.isEditingPill)
        #expect(editor.autocomplete.isOpen)
        #expect(editor.autocomplete.headerTitle == "weather")
        #expect(editor.autocomplete.selectedIndex == 0)
        let children = editor.labels
        #expect(children.count > 1)

        #expect(editor.press(.down) == .handled)
        #expect(editor.autocomplete.selectedItem?.label == children[1])
        #expect(editor.press(.up) == .handled)
        #expect(editor.autocomplete.selectedItem?.label == children[0])
        editor.press(.down)

        let back = editor.press(.left)
        #expect(back.consumesKey)
        #expect(editor.state.raw == "{{ ")
        #expect(editor.autocomplete.isOpen)
        #expect(editor.autocomplete.base == nil)
        #expect(editor.autocomplete.selectedIndex == 0)
        let root = try #require(editor.autocomplete.selectedItem?.label)

        let accept = editor.press(.enter)
        #expect(accept.consumesKey)
        #expect(editor.state.raw == "{{ \(root) }}")
        #expect(!editor.autocomplete.isOpen)
    }

    /// → and ↓ are claimed in exactly the same states.
    @Test func rightAndDownAreClaimedAlike() {
        let editor = EditorHarness()
        for key in [TemplateKey.right, .down, .up, .left, .enter, .tab] {
            #expect(!TemplateKeyRouter.claims(key, autocomplete: editor.autocomplete, isEditingPill: false))
        }
        editor.type("{{")
        for key in TemplateKey.allCases {
            #expect(TemplateKeyRouter.claims(key, autocomplete: editor.autocomplete, isEditingPill: true))
        }
    }

    @Test func dotDrillsInLikeRight() {
        let editor = EditorHarness()
        editor.type("{{ weather")
        let edit = editor.autocomplete.handleDot()
        #expect(edit?.applied(to: editor.state.raw) == "{{ weather.")
        #expect(editor.autocomplete.headerTitle == "weather")
    }

    /// Nothing to drill into or back out of: the caret moves as usual.
    @Test func rightAndLeftPassThroughWhenThereIsNoLevelToChange() {
        let editor = EditorHarness()
        editor.type("{{ now")
        #expect(editor.autocomplete.selectedItem?.isDrillable == false)
        #expect(editor.press(.right) == .passThrough)
        #expect(editor.press(.left) == .passThrough)
        #expect(editor.state.raw == "{{ now")
    }

    /// ⎋ closes the popover first, then the pill edit, and only then reaches the inspector (DESIGN §8).
    @Test func escapeClosesInnermostFirst() {
        let editor = EditorHarness()
        editor.type("{{ we")
        #expect(editor.press(.escape) == .handled)
        #expect(!editor.autocomplete.isOpen)
        #expect(editor.isEditingPill)
        #expect(editor.press(.escape) == .collapsePill)
        #expect(!editor.isEditingPill)
        #expect(!TemplateKeyRouter.claims(.escape, autocomplete: editor.autocomplete, isEditingPill: false))
        #expect(editor.press(.escape) == .passThrough)
    }

    /// ↩ / ⇥ with no rows let the text system have the key.
    @Test func acceptPassesThroughWithNoMatches() {
        let editor = EditorHarness()
        editor.type("{{ zzz")
        #expect(editor.autocomplete.isOpen)
        #expect(editor.autocomplete.items.isEmpty)
        #expect(editor.press(.enter) == .passThrough)
        #expect(editor.press(.tab) == .passThrough)
        let commands = TemplateKeyRouter.commandKeys(autocomplete: editor.autocomplete, isEditingPill: true)
        #expect(commands == [.up, .down, .left, .right, .escape])
    }

    /// The fallback key commands: none while nothing is open, ⎋ alone during a pill edit, all seven with rows.
    @Test func commandKeysFollowTheState() {
        let editor = EditorHarness()
        #expect(TemplateKeyRouter.commandKeys(autocomplete: editor.autocomplete, isEditingPill: false).isEmpty)
        #expect(TemplateKeyRouter.commandKeys(autocomplete: editor.autocomplete, isEditingPill: true) == [.escape])
        editor.type("{{ ")
        #expect(TemplateKeyRouter.commandKeys(autocomplete: editor.autocomplete, isEditingPill: true) == TemplateKey
            .allCases)
    }

    /// The popover list is keyed by item identity (its ForEach id and scroll target): a level change replaces
    /// every row, so the list can never keep showing the previous level.
    @Test func levelChangeReplacesEveryRowIdentity() {
        let editor = EditorHarness()
        editor.type("{{ ")
        let roots = Set(editor.autocomplete.items.map(\.id))
        editor.autocomplete.select(index: editor.labels.firstIndex(of: "weather") ?? 0)
        editor.press(.right)
        let children = Set(editor.autocomplete.items.map(\.id))
        #expect(!children.isEmpty)
        #expect(roots.isDisjoint(with: children))
        #expect(editor.autocomplete.selectedItem?.id == editor.autocomplete.items.first?.id)
    }
}
