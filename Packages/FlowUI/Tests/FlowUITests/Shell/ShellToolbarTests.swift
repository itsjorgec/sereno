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

    @Test func drawerTooltips() {
        #expect(ShellToolbar.Pane.drawer.tooltip(collapsed: false) == "Hide Runs & Events (⌘3)")
        #expect(ShellToolbar.Pane.drawer.tooltip(collapsed: true) == "Show Runs & Events (⌘3)")
    }

    @Test func symbols() {
        #expect(ShellToolbar.Pane.sidebar.symbol == "sidebar.leading")
        #expect(ShellToolbar.Pane.drawer.symbol == "rectangle.bottomthird.inset.filled")
        #expect(ShellToolbar.Pane.inspector.symbol == "sidebar.trailing")
    }

    @Test("each toggle mirrors its menu command and shortcut (D-55, D-58)")
    func commands() {
        #expect(ShellToolbar.Pane.sidebar.command == .toggleSidebar)
        #expect(ShellToolbar.Pane.drawer.command == .toggleDrawer)
        #expect(ShellToolbar.Pane.inspector.command == .toggleInspector)
        #expect(ShellToolbar.Pane.allCases.map(\.shortcut) == ["⌘1", "⌘3", "⌘2"])
    }

    @Test("the drawer is collapsed while the layout has it closed")
    func drawerCollapsedState() {
        var layout = PaneLayout()
        #expect(ShellToolbar.Pane.drawer.isCollapsed(in: layout))
        layout.drawerOpen = true
        #expect(!ShellToolbar.Pane.drawer.isCollapsed(in: layout))
        layout.sidebarCollapsed = true
        #expect(ShellToolbar.Pane.sidebar.isCollapsed(in: layout))
        #expect(!ShellToolbar.Pane.inspector.isCollapsed(in: layout))
    }

    @Test("the drawer toggle drives the same state as ⌘3, scoped to the open Flow")
    @MainActor
    func drawerToggleDrivesLayout() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        model.openRunsDrawer()
        ShellToolbar.Pane.drawer.toggle(model)
        #expect(!model.layout.drawerOpen)
        ShellToolbar.Pane.drawer.toggle(model)
        #expect(model.layout.drawerOpen)
        #expect(model.drawerScope == .openFlow)
        ShellToolbar.Pane.sidebar.toggle(model)
        ShellToolbar.Pane.inspector.toggle(model)
        #expect(model.layout.sidebarCollapsed)
        #expect(model.layout.inspectorCollapsed)
    }

    @Test(arguments: ActionType.allCases)
    func actionTooltipNamesTheType(type: ActionType) {
        let text = CommandPalette.tooltip(for: type)
        #expect(!type.summaryDescription.isEmpty)
        #expect(text.contains(type.label))
        #expect(text.contains(type.summaryDescription))
    }
}
