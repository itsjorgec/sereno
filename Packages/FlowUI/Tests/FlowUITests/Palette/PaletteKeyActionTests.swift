// PaletteKeyActionTests — the palette field's key mapping (`FieldKeyAction`): one ⎋ dismisses, ↑↓ move, ↩ submits,
// and nothing is claimed while IME text is being composed.

@testable import FlowUI
import Testing

struct PaletteKeyActionTests {
    @Test("⎋ ↑ ↓ ↩ map to dismiss, move up, move down, submit")
    func mapping() {
        #expect(FieldKeyAction.action(for: .escape, composing: false) == .dismiss)
        #expect(FieldKeyAction.action(for: .upArrow, composing: false) == .move(-1))
        #expect(FieldKeyAction.action(for: .downArrow, composing: false) == .move(1))
        #expect(FieldKeyAction.action(for: .returnKey, composing: false) == .submit)
    }

    @Test("composition owns every key", arguments: FieldKey.allCases)
    func composingYields(key: FieldKey) {
        #expect(FieldKeyAction.action(for: key, composing: true) == nil)
    }

    @Test("the palette claims ⎋ ↑ ↓ as key commands; ↩ stays with the delegate")
    func claimedWithMove() {
        #expect(FieldKeyAction.claimedKeys(handlesMove: true, composing: false) == [.escape, .upArrow, .downArrow])
    }

    @Test("a field without a selection claims only ⎋, and nothing while composing")
    func claimedWithoutMove() {
        #expect(FieldKeyAction.claimedKeys(handlesMove: false, composing: false) == [.escape])
        #expect(FieldKeyAction.claimedKeys(handlesMove: true, composing: true).isEmpty)
    }
}
