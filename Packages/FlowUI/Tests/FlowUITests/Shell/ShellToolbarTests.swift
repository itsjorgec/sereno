import FlowEngine
@testable import FlowUI
import Testing

@Suite("Shell toolbar")
struct ShellToolbarTests {
    @Test func sidebarTooltips() {
        #expect(ShellToolbar.Pane.sidebar.tooltip(collapsed: false) == "Hide Sidebar (⌘1)")
        #expect(ShellToolbar.Pane.sidebar.tooltip(collapsed: true) == "Show Sidebar (⌘1)")
    }

    @Test func inspectorTooltips() {
        #expect(ShellToolbar.Pane.inspector.tooltip(collapsed: false) == "Hide Inspector (⌘2)")
        #expect(ShellToolbar.Pane.inspector.tooltip(collapsed: true) == "Show Inspector (⌘2)")
    }

    @Test func symbols() {
        #expect(ShellToolbar.Pane.sidebar.symbol == "sidebar.leading")
        #expect(ShellToolbar.Pane.inspector.symbol == "sidebar.trailing")
    }

    @Test(arguments: ActionType.allCases)
    func actionTooltipNamesTheType(type: ActionType) {
        let text = CommandPalette.tooltip(for: type)
        #expect(!type.summaryDescription.isEmpty)
        #expect(text.contains(type.label))
        #expect(text.contains(type.summaryDescription))
    }
}
