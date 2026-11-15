// PanelMenuTests — the panel card menu's pure key rules (D-123): rows and hints, which key does what, the highlight's
// moves, and which key presses the menu reads at all (no ⌘, ⌥ or ⌃).

@testable import FlowUI
import SwiftUI
import Testing

struct PanelMenuTests {
    @Test("Three rows, top to bottom, with their key hints and spoken keys")
    func rows() {
        #expect(PanelMenuState.items == [.edit, .duplicate, .delete])
        #expect(PanelMenuState.items.map(\.title) == ["Edit…", "Duplicate", "Delete…"])
        #expect(PanelMenuState.items.map(\.keyHint) == ["E", "D", "⌫"])
        #expect(PanelMenuState.items.map(\.spokenTitle) == ["Edit", "Duplicate", "Delete"])
        #expect(PanelMenuState.items.map(\.spokenKey) == ["E", "D", "Delete key"])
        #expect(PanelMenuState.items.filter(\.isDestructive) == [.delete])
    }

    @Test("E, D and ⌫ trigger their row; other letters are not the menu's")
    func letters() {
        var state = PanelMenuState()
        #expect(state.handle(.letter("e")) == .trigger(.edit))
        #expect(state.handle(.letter("d")) == .trigger(.duplicate))
        #expect(state.handle(.delete) == .trigger(.delete))
        #expect(state.handle(.letter("x")) == .ignored)
        #expect(state.highlight == nil)
    }

    @Test("⎋ closes without acting")
    func escape() {
        var state = PanelMenuState(highlight: .duplicate)
        #expect(state.handle(.escape) == .close)
    }

    @Test("↓ from nothing highlights Edit, ↑ from nothing Delete…; moves stop at either end")
    func arrows() {
        var state = PanelMenuState()
        #expect(state.handle(.down) == .handled)
        #expect(state.highlight == .edit)
        _ = state.handle(.up)
        #expect(state.highlight == .edit, "stops at the top")
        _ = state.handle(.down)
        _ = state.handle(.down)
        #expect(state.highlight == .delete)
        _ = state.handle(.down)
        #expect(state.highlight == .delete, "stops at the bottom")

        var fromNothing = PanelMenuState()
        _ = fromNothing.handle(.up)
        #expect(fromNothing.highlight == .delete)
    }

    @Test("↩ triggers the highlighted row, and does nothing with none")
    func enter() {
        var state = PanelMenuState()
        #expect(state.handle(.enter) == .handled)
        _ = state.handle(.down)
        _ = state.handle(.down)
        #expect(state.handle(.enter) == .trigger(.duplicate))
    }

    @Test("Key presses: letters lowercased with or without ⇧, arrows, ↩, ⎋, ⌫ and ⌦; nothing with ⌘, ⌥ or ⌃")
    func keyReading() {
        #expect(PanelMenuKey.from(key: KeyEquivalent("e"), characters: "e", modifiers: []) == .letter("e"))
        #expect(PanelMenuKey.from(key: KeyEquivalent("E"), characters: "E", modifiers: .shift) == .letter("e"))
        #expect(PanelMenuKey.from(key: KeyEquivalent("d"), characters: "d", modifiers: .capsLock) == .letter("d"))
        #expect(PanelMenuKey.from(key: .upArrow, characters: "", modifiers: []) == .up)
        #expect(PanelMenuKey.from(key: .downArrow, characters: "", modifiers: []) == .down)
        #expect(PanelMenuKey.from(key: .return, characters: "\r", modifiers: []) == .enter)
        #expect(PanelMenuKey.from(key: .escape, characters: "", modifiers: []) == .escape)
        #expect(PanelMenuKey.from(key: .delete, characters: "", modifiers: []) == .delete)
        #expect(PanelMenuKey.from(key: .deleteForward, characters: "", modifiers: []) == .delete)
        for modifier in [EventModifiers.command, .option, .control] {
            #expect(PanelMenuKey.from(key: KeyEquivalent("d"), characters: "d", modifiers: modifier) == nil)
            #expect(PanelMenuKey.from(key: .delete, characters: "", modifiers: modifier) == nil)
        }
        #expect(PanelMenuKey.from(key: KeyEquivalent("1"), characters: "1", modifiers: []) == nil)
        #expect(PanelMenuKey.from(key: .space, characters: " ", modifiers: []) == nil)
    }

    @Test("Each panel's menu has its own id in the host")
    func menuIDs() {
        let first = UUID()
        let second = UUID()
        #expect(PanelMenuButton.menuID(first) != PanelMenuButton.menuID(second))
        #expect(PanelMenuButton.menuID(first) == PanelMenuButton.menuID(first))
    }
}
