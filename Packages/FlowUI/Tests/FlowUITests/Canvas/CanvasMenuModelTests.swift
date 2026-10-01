// CanvasMenuModelTests — the DESIGN §6 context menus: items, order, separators, shortcut hints, ✓ toggles,
// and the valid-target lists behind "Connect to…" and the connection drag.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas context menus")
struct CanvasMenuModelTests {
    private func titles(_ sections: CanvasMenuSections) -> [[String]] {
        sections.map { $0.map(\.title) }
    }

    @Test("Node menu: DESIGN §6 order, separators and shortcut hints")
    func node() {
        let action = Action(slug: "fetch", type: .httpRequest, name: "Fetch")
        let sections = CanvasMenuModel.node(action, isReturn: false)
        #expect(titles(sections) == [
            ["Run from here", "Test this action"],
            ["Edit name", "Duplicate", "Disable"],
            ["Copy", "Copy as JSON"],
            ["Set as Flow return", "Add note"],
            ["Delete"],
        ])
        let hints = sections.flatMap(\.self).map { $0.shortcut?.display }
        #expect(hints == ["⌘R", "⇧⌘R", "⌘L", "⌘D", "⌘E", "⌘C", nil, nil, nil, "⌫"])
        #expect(sections.last?.first?.isDestructive == true)
    }

    @Test("Device types get Open device; disabled nodes offer Enable; the return node offers Clear")
    func nodeVariants() {
        var lamp = Action(slug: "lamp", type: .deviceAction, name: "Lamp")
        lamp.enabled = false
        let sections = CanvasMenuModel.node(lamp, isReturn: true)
        #expect(titles(sections)[1][2] == "Enable")
        #expect(sections[1][2].command == .toggleEnabled(enable: true))
        #expect(titles(sections)[3][0] == "Clear Flow return")
        #expect(sections[3][0].command == .setReturn(nil))
        #expect(titles(sections)[4] == ["Open device"])
        #expect(titles(sections)[5] == ["Delete"])
    }

    @Test("Edge menu: Insert action… — Delete edge")
    func edge() {
        let edge = Edge(from: "a", to: "b")
        #expect(titles(CanvasMenuModel.edge(edge)) == [["Insert action…"], ["Delete edge"]])
        #expect(CanvasMenuModel.edge(edge)[0][0].command == .insertAction(edge))
    }

    @Test("Canvas menu: three ✓ toggles bound to the options; Auto-layout follows its handler")
    func canvas() {
        var options = CanvasOptions()
        options.snapToGrid = false
        let sections = CanvasMenuModel.canvas(options: options, canAutoLayout: false)
        #expect(titles(sections) == [
            ["Add action…", "Paste"],
            ["Select all"],
            ["Fit to screen", "Auto-layout"],
            ["Show grid", "Snap to grid", "Show minimap"],
        ])
        #expect(sections[3].map(\.isChecked) == [true, false, true])
        #expect(sections[2][1].isEnabled == false)
        #expect(sections[2][1].shortcut?.display == "⇧⌥L")
        #expect(sections[0][0].shortcut?.display == "⌘K")
        #expect(CanvasMenuModel.canvas(options: options, canAutoLayout: true)[2][1].isEnabled)
    }

    @Test("Valid targets: no self, no triggers, no duplicates (DESIGN §5)")
    func validTargets() {
        let flow = CanvasSceneDiffTests.base
        let fromB = CanvasMenuModel.validTargets(from: CanvasPortRef(slug: "b", port: .true), in: flow)
        #expect(fromB == ["d"]) // not a (trigger), not b (self), not c (already connected on `true`)
        let fromError = CanvasMenuModel.validTargets(from: CanvasPortRef(slug: "c", port: .error), in: flow)
        #expect(fromError == ["b", "d"])
        let fromTrigger = CanvasMenuModel.validTargets(from: CanvasPortRef(slug: "a", port: .error), in: flow)
        #expect(fromTrigger.isEmpty) // triggers have no error port (D-02)
    }

    @Test("Port menus: output lists targets by name; input offers sources and Disconnect all inputs")
    func ports() {
        let flow = CanvasSceneDiffTests.base
        let output = CanvasMenuModel.outputPort(CanvasPortRef(slug: "b", port: .true), in: flow)
        #expect(output.count == 1 && output[0].count == 1)
        #expect(output[0][0].title == "Connect to…")
        #expect(output[0][0].children.map(\.command) == [.connect(Edge(from: "b", port: .true, to: "d"))])
        #expect(output[0][0].children.first?.title == "D  d")

        let input = CanvasMenuModel.inputPort("c", in: flow)
        #expect(input[0].map(\.title) == ["Connect to…", "Disconnect all inputs"])
        #expect(input[0][1].isEnabled)
        let sources = input[0][0].children.compactMap(\.command)
        #expect(sources.contains(.connect(Edge(from: "a", to: "c"))))
        #expect(!sources.contains(.connect(Edge(from: "c", to: "c"))))

        let empty = CanvasMenuModel.outputPort(CanvasPortRef(slug: "a", port: .default), in: Flow(slug: "e", name: "E"))
        #expect(empty[0][0].children.map(\.title) == ["No valid targets"])
        #expect(!empty[0][0].isEnabled)
    }

    @Test("Shortcut glyphs render in macOS order")
    func shortcutDisplay() {
        #expect(CanvasShortcut("l", [.command, .shift, .option]).display == "⇧⌥⌘L")
        #expect(CanvasShortcut(CanvasShortcut.delete).display == "⌫")
        #expect(CanvasShortcut("0", .command).display == "⌘0")
    }
}
