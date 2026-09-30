// UndoStackTests — snapshot undo with token coalescing (DESIGN §5, ADR 0027 §2).

import FlowUI
import Foundation
import Testing

@Suite("Undo stack")
struct UndoStackTests {
    let t0 = Date(timeIntervalSince1970: 0)

    @Test("undo returns the previous value and redo the undone one")
    func undoRedo() {
        var stack = UndoStack<Int>()
        stack.record(0, at: t0)
        stack.record(1, at: t0.addingTimeInterval(1))
        #expect(stack.undo(current: 2) == 1)
        #expect(stack.undo(current: 1) == 0)
        #expect(stack.undo(current: 0) == nil)
        #expect(stack.redo(current: 0) == 1)
        #expect(stack.redo(current: 1) == 2)
        #expect(!stack.canRedo)
    }

    @Test("edits with one token within 500 ms coalesce into one entry, measured from the last edit")
    func coalescesWithinWindow() {
        var stack = UndoStack<String>()
        let pushed1 = stack.record("", token: "name", at: t0)
        #expect(pushed1)
        let pushed2 = stack.record("a", token: "name", at: t0.addingTimeInterval(0.4))
        #expect(!pushed2)
        let pushed3 = stack.record("ab", token: "name", at: t0.addingTimeInterval(0.8))
        #expect(!pushed3)
        #expect(stack.undoCount == 1)
        #expect(stack.undo(current: "abc") == "")
    }

    @Test("a pause longer than the window, or another token, starts a new entry")
    func windowAndTokenSplit() {
        var stack = UndoStack<String>()
        stack.record("", token: "name", at: t0)
        let pushed4 = stack.record("a", token: "name", at: t0.addingTimeInterval(0.6))
        #expect(pushed4)
        let pushed5 = stack.record("ab", token: "notes", at: t0.addingTimeInterval(0.7))
        #expect(pushed5)
        let pushed6 = stack.record("abc", at: t0.addingTimeInterval(0.8))
        #expect(pushed6)
        #expect(stack.undoCount == 4)
    }

    @Test("an infinite window coalesces a whole drag until coalescing is broken")
    func dragWindow() {
        var stack = UndoStack<Int>()
        stack.record(0, token: "drag", window: .infinity, at: t0)
        let pushed7 = stack.record(1, token: "drag", window: .infinity, at: t0.addingTimeInterval(30))
        #expect(!pushed7)
        stack.breakCoalescing()
        let pushed8 = stack.record(2, token: "drag", window: .infinity, at: t0.addingTimeInterval(31))
        #expect(pushed8)
        #expect(stack.undoCount == 2)
    }

    @Test("recording clears redo and the limit drops the oldest entries")
    func redoClearedAndLimit() {
        var stack = UndoStack<Int>(limit: 3)
        for value in 0 ..< 5 {
            stack.record(value, at: t0.addingTimeInterval(Double(value)))
        }
        #expect(stack.undoCount == 3)
        #expect(stack.undo(current: 5) == 4)
        #expect(stack.canRedo)
        stack.record(9, at: t0.addingTimeInterval(10))
        #expect(!stack.canRedo)
    }
}
