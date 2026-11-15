// PanelMenuGridHostedTests — the panel card menu inside the real grid (D-123): `DashboardGridHost` puts the app menu
// host around the grid, so a card's "…" opens the app's own menu there (a lone card with no host opens nothing), and
// closing the menu gives the keyboard back to the grid (`.tableHeaderMenuReturnsFocus`), so ⌫ and the arrows act on
// the selected panel without a click. Offscreen in a never-shown window; the menu is opened as a click on "…" would
// (`PanelMenuProbe.openers`) and keys are pressed through `PanelMenuProbe`; the grid's focus is read through
// `DashboardGridProbe`. Waits are bounded polls, never a fixed sleep alone.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    @MainActor
    private final class GridMenuHarness {
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: some View) {
            PanelMenuProbe.reset()
            DashboardGridProbe.isFocused = false
            host = NSHostingView(rootView: AnyView(view))
            let size = CGSize(width: 1200, height: 800)
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
        }

        /// Waits (bounded at about 2 s, or `passes` × 20 ms) until `condition` holds, laying the window out each pass.
        func wait(passes: Int = 100, until condition: () -> Bool) async -> Bool {
            for _ in 0 ..< passes {
                if condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            return condition()
        }

        /// Clicks the "…" of `panel` once its button is on screen.
        func openMenu(of panel: Panel.ID) async -> Bool {
            let id = PanelMenuButton.menuID(panel)
            guard await wait(until: { PanelMenuProbe.openers[id] != nil }) else { return false }
            PanelMenuProbe.openers[id]?()
            return true
        }

        func close() {
            window.contentView = nil
            window.close()
            PanelMenuProbe.reset()
        }
    }

    extension SectionGridInvalidationTests {
        private func openDashboard() async -> (DashboardModel, Panel) {
            let panels = Dashboard.humidityPanels()
            let model = DashboardModel(
                store: InMemoryDashboardStore(dashboards: [
                    Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: panels),
                ]),
                autosaveDelay: nil
            )
            await model.activate(slug: Dashboard.homeSlug)
            return (model, panels[0])
        }

        @Test("Panel menu in the grid: the grid's host draws the card's menu (no system popover)")
        func panelMenuInGridHost() async {
            let (model, panel) = await openDashboard()
            let harness = GridMenuHarness(DashboardGridHost(model: model))
            defer {
                harness.close()
                model.deactivate()
            }
            #expect(await harness.openMenu(of: panel.id), "the card's button is on screen")
            #expect(await harness.wait { PanelMenuProbe.press != nil }, "the menu drew in the grid's host")
            #expect(PanelMenuProbe.rows.map(\.hint) == ["E", "D", "⌫"])
        }

        @Test("Panel menu without a host: a lone card's \"…\" opens nothing (the popover fallback is gone)")
        func panelMenuWithoutHost() async {
            let panel = Dashboard.humidityPanels()[0]
            let runner = PanelRunner(query: { _, _, _ in DashboardModel.emptyResult }, signals: nil)
            let harness = GridMenuHarness(
                PanelCardView(
                    panel: panel, runner: runner, isEditingLayout: false, isSelected: false,
                    onEdit: {}, onDuplicate: {}, onDelete: {}
                )
                .frame(width: 420, height: 260)
            )
            defer { harness.close() }
            #expect(await harness.openMenu(of: panel.id))
            let drew = await harness.wait(passes: 10) { PanelMenuProbe.press != nil }
            #expect(!drew, "no host, no menu")
        }

        @Test("Panel menu in the grid: closing it gives the keyboard back to the grid")
        func panelMenuReturnsFocus() async {
            let (model, panel) = await openDashboard()
            model.document?.selectedPanelID = panel.id
            let harness = GridMenuHarness(DashboardGridHost(model: model))
            defer {
                harness.close()
                model.deactivate()
            }
            #expect(await harness.openMenu(of: panel.id))
            #expect(await harness.wait { PanelMenuProbe.press != nil }, "the menu opened")
            #expect(await harness.wait { !DashboardGridProbe.isFocused }, "the open menu holds the keyboard")
            #expect(PanelMenuProbe.press?(.escape) == true)
            #expect(await harness.wait { PanelMenuProbe.press == nil }, "⎋ closed the menu")
            #expect(await harness.wait { DashboardGridProbe.isFocused }, "the grid has the keyboard again")
            #expect(model.document?.selectedPanelID == panel.id, "the panel is still selected for ⌫ and the arrows")
        }
    }
#endif
