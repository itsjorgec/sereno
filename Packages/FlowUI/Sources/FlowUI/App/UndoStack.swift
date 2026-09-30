// UndoStack — snapshot undo for the editor document (ADR 0027 §2, DESIGN §5 "Undo/redo").
//
// The Flow is a small value type, so every entry is the whole value before an edit. Edits that carry the same
// coalescing token within the window (typing in one field: 500 ms; a drag: until it ends) fold into one entry.

import Foundation

/// A bounded undo/redo stack of value snapshots with token-based coalescing (DESIGN §5, ADR 0027 §2).
public struct UndoStack<Value: Sendable>: Sendable {
    /// DESIGN §5: "typing in one field coalesces within 500 ms".
    public static var typingWindow: TimeInterval {
        0.5
    }

    struct Entry: Sendable {
        var value: Value
        var token: String?
        var window: TimeInterval
        var lastEditAt: Date
    }

    private(set) var undoEntries: [Entry] = []
    private(set) var redoValues: [Value] = []
    /// The most entries kept; the oldest is dropped beyond it.
    public let limit: Int

    public init(limit: Int = 500) {
        self.limit = max(1, limit)
    }

    public var canUndo: Bool {
        !undoEntries.isEmpty
    }

    public var canRedo: Bool {
        !redoValues.isEmpty
    }

    public var undoCount: Int {
        undoEntries.count
    }

    public var redoCount: Int {
        redoValues.count
    }

    /// Records `before`, the value an edit is about to replace, and clears the redo stack.
    ///
    /// When `token` matches the newest entry's token and the previous edit with that token was less than that
    /// entry's window ago, the edit coalesces into the entry (whose snapshot stays the older value) and this
    /// returns `false`. Otherwise a new entry is pushed and this returns `true`.
    @discardableResult
    public mutating func record(
        _ before: Value,
        token: String? = nil,
        window: TimeInterval = UndoStack.typingWindow,
        at now: Date
    ) -> Bool {
        redoValues.removeAll()
        if let token, var last = undoEntries.last, last.token == token,
           now.timeIntervalSince(last.lastEditAt) < last.window
        {
            last.lastEditAt = now
            undoEntries[undoEntries.count - 1] = last
            return false
        }
        undoEntries.append(Entry(value: before, token: token, window: window, lastEditAt: now))
        if undoEntries.count > limit {
            undoEntries.removeFirst(undoEntries.count - limit)
        }
        return true
    }

    /// Ends coalescing into the newest entry: the next edit pushes a new one whatever its token.
    public mutating func breakCoalescing() {
        guard !undoEntries.isEmpty else { return }
        undoEntries[undoEntries.count - 1].token = nil
    }

    /// Pops the newest snapshot and pushes `current` onto the redo stack; `nil` when there is nothing to undo.
    public mutating func undo(current: Value) -> Value? {
        guard let entry = undoEntries.popLast() else { return nil }
        redoValues.append(current)
        return entry.value
    }

    /// Pops the newest redo value and pushes `current` back as an undo entry; `nil` when there is nothing to redo.
    public mutating func redo(current: Value) -> Value? {
        guard let value = redoValues.popLast() else { return nil }
        undoEntries.append(Entry(value: current, token: nil, window: 0, lastEditAt: .distantPast))
        return value
    }

    /// Forgets every entry (a different Flow was loaded).
    public mutating func removeAll() {
        undoEntries.removeAll()
        redoValues.removeAll()
    }
}
