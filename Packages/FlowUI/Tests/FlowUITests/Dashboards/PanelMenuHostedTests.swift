// PanelMenuHostedTests — the panel card's "…" menu (D-123) on a hosted card, offscreen in a never-shown window, under
// the app menu host the grid uses (`.tableHeaderMenuHost`, as `.appMenuHost()` puts it). The menu is opened through
// the host's open request (the button answers it as a click would) and keys are pressed through `PanelMenuProbe`
// (an offscreen host takes no key events): it shows three rows with E / D / ⌫; E, D and ⌫ call their action once and
// close; ↑ ↓ ↩ trigger the highlighted row; ⎋ closes without a call; with the menu closed no key handler exists; a
// window resize closes it. Waits are bounded polls, never a fixed sleep alone.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    @testable import FlowUI
    import Foundation
    import Observation
    import SwiftUI
    import Testing

    @MainActor
    @Observable
    private final class PanelMenuCalls {
        var edits = 0
        var duplicates = 0
        var deletes = 0

        var total: Int {
            edits + duplicates + deletes
        }
    }

    private struct PanelMenuFixture: View {
        let panel: Panel
        let runner: PanelRunner
        let center: TableHeaderMenuCenter
        let calls: PanelMenuCalls

        var body: some View {
            VStack {
                PanelCardView(
                    panel: panel, runner: runner, isEditingLayout: false, isSelected: false,
                    onEdit: { calls.edits += 1 }, onDuplicate: { calls.duplicates += 1 },
                    onDelete: { calls.deletes += 1 }
                )
                .frame(width: 420, height: 260)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tableHeaderMenuHost(center)
        }
    }

    @MainActor
    private final class PanelMenuHarness {
        let window: NSWindow
        let host: NSHostingView<AnyView>
        let center = TableHeaderMenuCenter()
        let calls = PanelMenuCalls()
        let panel: Panel

        init() {
            PanelMenuProbe.reset()
            panel = Dashboard.humidityPanels()[0]
            let runner = PanelRunner(query: { _, _, _ in DashboardModel.emptyResult }, signals: nil)
            host = NSHostingView(rootView: AnyView(
                PanelMenuFixture(panel: panel, runner: runner, center: center, calls: calls)
            ))
            let size = CGSize(width: 900, height: 600)
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }

        var menuID: String {
            PanelMenuButton.menuID(panel.id)
        }

        var isOpen: Bool {
            center.openColumn == menuID && PanelMenuProbe.press != nil
        }

        /// Waits (bounded at about 2 s) until `condition` holds, laying the window out every 20 ms.
        func wait(until condition: () -> Bool) async -> Bool {
            for _ in 0 ..< 100 {
                if condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            return condition()
        }

        func open() async -> Bool {
            // The request is taken once the card's button is on screen (it registers as it appears).
            guard await wait(until: { center.requestOpen(menuID) }) else { return false }
            return await wait { isOpen }
        }

        func press(_ key: PanelMenuKey) -> Bool {
            PanelMenuProbe.press?(key) ?? false
        }

        func closed() async -> Bool {
            await wait { center.openColumn == nil && PanelMenuProbe.press == nil }
        }

        func resize(to size: CGSize) {
            window.setContentSize(size)
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
        }

        func close() {
            window.contentView = nil
            window.close()
            PanelMenuProbe.reset()
        }
    }

    /// Part of the serialized hosted suite: `PanelMenuProbe` is one global.
    extension SectionGridInvalidationTests {
        @Test("Panel menu: opening shows Edit… E, Duplicate D, Delete… ⌫, nothing highlighted")
        func panelMenuRows() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open(), "the card's menu opened in the host")
            #expect(PanelMenuProbe.rows == [
                .init(title: "Edit…", hint: "E"), .init(title: "Duplicate", hint: "D"),
                .init(title: "Delete…", hint: "⌫"),
            ])
            #expect(PanelMenuProbe.highlight == nil)
            #expect(harness.calls.total == 0)
        }

        @Test("Panel menu: E calls Edit once and closes")
        func panelMenuE() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            #expect(harness.press(.letter("e")))
            #expect(await harness.closed(), "the menu closed")
            #expect(harness.calls.edits == 1 && harness.calls.total == 1)
        }

        @Test("Panel menu: D calls Duplicate once and closes")
        func panelMenuD() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            #expect(harness.press(.letter("d")))
            #expect(await harness.closed())
            #expect(harness.calls.duplicates == 1 && harness.calls.total == 1)
        }

        @Test("Panel menu: ⌫ calls Delete once and closes")
        func panelMenuDelete() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            #expect(harness.press(.delete))
            #expect(await harness.closed())
            #expect(harness.calls.deletes == 1 && harness.calls.total == 1)
        }

        @Test("Panel menu: ↓ ↓ ↑ ↓ then ↩ triggers the highlighted row (Duplicate)")
        func panelMenuArrows() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            for key in [PanelMenuKey.down, .down, .up, .down] {
                #expect(harness.press(key))
                _ = await harness.wait { PanelMenuProbe.highlight != nil }
            }
            #expect(await harness.wait { PanelMenuProbe.highlight == .duplicate }, "the highlight is drawn")
            #expect(harness.calls.total == 0, "moving the highlight triggers nothing")
            #expect(harness.press(.enter))
            #expect(await harness.closed())
            #expect(harness.calls.duplicates == 1 && harness.calls.total == 1)
        }

        @Test("Panel menu: ⎋ closes without a call; another letter is not taken")
        func panelMenuEscape() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            #expect(!harness.press(.letter("x")), "not the menu's key")
            #expect(harness.press(.escape))
            #expect(await harness.closed())
            #expect(harness.calls.total == 0)
        }

        @Test("Panel menu: with the menu closed no key handler exists, so E does nothing")
        func panelMenuClosedKeys() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(PanelMenuProbe.press == nil, "never opened")
            #expect(!harness.press(.letter("e")))
            #expect(await harness.open())
            #expect(harness.press(.escape))
            #expect(await harness.closed())
            #expect(!harness.press(.letter("e")), "closed again")
            #expect(harness.calls.total == 0)
        }

        @Test("Panel menu: a window resize closes the open menu (it was placed in the old frame)")
        func panelMenuResize() async {
            let harness = PanelMenuHarness()
            defer { harness.close() }
            #expect(await harness.open())
            harness.resize(to: CGSize(width: 900, height: 500))
            #expect(await harness.closed(), "the resize closed the menu")
            #expect(harness.calls.total == 0)
        }
    }
#endif
