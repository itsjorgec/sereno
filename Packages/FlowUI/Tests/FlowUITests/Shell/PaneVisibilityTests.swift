// PaneVisibilityTests — D-76 (the runs drawer belongs to the Flows section) and D-77 (the toolbar's Flow chooser
// shows only while the sidebar is collapsed), checked on `PaneLayout`, `AppModel` and the menu bindings.

@testable import FlowUI
import Testing

@Suite("Pane visibility (D-76, D-77)")
@MainActor
struct PaneVisibilityTests {
    @Test("drawer visible = section is Flows AND remembered open", arguments: AppSection.allCases)
    func drawerVisibility(section: AppSection) {
        var layout = PaneLayout()
        #expect(!layout.showsDrawer(in: section))
        layout.drawerOpen = true
        #expect(layout.showsDrawer(in: section) == (section == .flows))
        #expect(PaneLayout.drawerAvailable(in: section) == (section == .flows))
    }

    @Test("switching sections hides the drawer without changing the remembered state")
    func switchingKeepsRememberedState() throws {
        let defaults = try UITest.defaults()
        let model = AppModel(runtime: UITest.runtime(), defaults: defaults)
        model.selectedSection = .flows
        model.toggleDrawer()
        #expect(model.showsDrawer)
        for section in AppSection.allCases where section != .flows {
            model.selectedSection = section
            #expect(!model.showsDrawer)
            #expect(model.layout.drawerOpen)
        }
        model.selectedSection = .flows
        #expect(model.showsDrawer)
        #expect(PaneLayout.load(from: defaults).drawerOpen, "the persisted flag is untouched")
    }

    @Test("⌘3 is disabled outside Flows and does not change the remembered state there")
    func toggleDrawerDisabledOutsideFlows() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        model.selectedSection = .flows
        #expect(relay.isEnabled(.toggleDrawer))
        for section in AppSection.allCases where section != .flows {
            model.selectedSection = section
            #expect(!relay.isEnabled(.toggleDrawer))
            #expect(!relay.perform(.toggleDrawer))
            model.toggleDrawer()
            #expect(!model.layout.drawerOpen)
        }
    }

    @Test("the palette's Commands group omits the drawer toggle outside Flows")
    func paletteOmitsDrawerOutsideFlows() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        model.selectedSection = .devices
        let disabled = Set(MenuCommand.allCases.filter { !relay.isEnabled($0) })
        #expect(disabled.contains(.toggleDrawer))
    }

    @Test("the Runs sidebar row switches to Flows and opens the drawer in all-Flows mode")
    func runsRowSwitchesToFlows() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        model.selectedSection = .data
        model.openRunsDrawer()
        #expect(model.selectedSection == .flows)
        #expect(model.drawerScope == .allFlows)
        #expect(model.showsDrawer)
    }

    @Test("chooser visible = sidebar collapsed, in every section", arguments: AppSection.allCases)
    func chooserVisibility(section: AppSection) throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults())
        model.selectedSection = section
        #expect(!model.showsFlowChooser)
        model.toggleSidebar()
        #expect(model.showsFlowChooser)
        model.toggleSidebar()
        #expect(!model.showsFlowChooser)
    }
}
