// MenuTests — the menu model (every DESIGN §7 shortcut once), the keyboard map, the relay and the shell bindings.

import FlowEngine
import FlowFormat
@testable import FlowUI
import Foundation
import Testing

@Suite("Menu model")
struct MenuModelTests {
    /// The shortcuts DESIGN §7 gives to commands a menu item can carry.
    static let expected: [(MenuCommand, String)] = [
        (.commandPalette, "⌘K"), (.newFlow, "⌘N"), (.save, "⌘S"), (.runFlow, "⌘R"), (.testAction, "⌘⇧R"),
        (.toggleEnabled, "⌘E"), (.toggleDrawer, "⌘3"), (.toggleSidebar, "⌘1"), (.toggleInspector, "⌘2"),
        (.findInFlow, "⌘F"), (.findAcrossFlows, "⌘⇧F"), (.rename, "⌘L"), (.duplicate, "⌘D"),
        (.zoomIn, "⌘+"), (.zoomOut, "⌘−"), (.fit, "⌘0"), (.actualSize, "⌘⇧0"), (.autoLayout, "⇧⌥L"),
        (.importFlow, "⌘⇧I"), (.exportFlow, "⌘⇧E"), (.settings, "⌘,"),
        (.back, "⌘["), (.forward, "⌘]"),
        (.dashboardsSection, "⌘5"), (.addDashboard, "⌘⇧N"), (.addPanel, "⌘⌥N"), (.refreshDashboard, "⌘⌥R"),
    ]

    @Test("No menu item, shortcut or keyboard-map row for Edit Layout (D-125)")
    func noEditLayout() {
        #expect(!MenuModel.commands.contains { $0.title == "Edit Layout" })
        #expect(!MenuCommand.allCases.contains { $0.shortcut?.display == "⌘⌥E" })
        #expect(!KeyboardMap.entries.contains { $0.keys.contains("⌘⌥E") })
    }

    @Test("every DESIGN §7 menu shortcut is carried by exactly one menu item", arguments: expected.map(\.1))
    func shortcutOnce(display: String) {
        let owners = MenuModel.commands.filter { $0.shortcut?.display == display }
        #expect(owners.count == 1)
    }

    @Test("each command has the shortcut DESIGN §7 gives it", arguments: expected.map(\.0))
    func shortcutValues(command: MenuCommand) {
        let want = Self.expected.first { $0.0 == command }?.1
        #expect(command.shortcut?.display == want)
    }

    @Test("no two commands share a key equivalent")
    func noDuplicateKeys() {
        let keys = MenuCommand.allCases.compactMap(\.shortcut).map { "\($0.input)/\($0.modifiers.rawValue)" }
        #expect(Set(keys).count == keys.count)
    }

    @Test("every command appears in the menus exactly once")
    func commandsOnce() {
        let carried = MenuModel.commands
        #expect(Set(carried) == Set(MenuCommand.allCases))
        #expect(carried.count == MenuCommand.allCases.count)
    }

    @Test("File, Edit, Flow, View and Help carry the commands the brief lists")
    func menuContents() {
        func commands(_ menu: MenuModel.Menu) -> [MenuCommand] {
            menu.items.flatMap { item -> [MenuCommand] in
                switch item {
                case let .command(command): [command]
                case let .submenu(_, commands): commands
                case .separator: []
                }
            }
        }
        #expect(commands(MenuModel.file).starts(with: [.newFlow, .save, .importFlow, .exportFlow]))
        #expect(commands(MenuModel.edit) == [.duplicate, .rename, .toggleEnabled])
        #expect(commands(MenuModel.flow).starts(with: [.runFlow, .testAction, .autoLayout, .setAsReturn]))
        #expect(commands(MenuModel.view).contains(.toggleMinimap))
        #expect(commands(MenuModel.view).contains(.themeDark))
        #expect(commands(MenuModel.help) == [.openDocs, .keyboardShortcuts])
    }

    @Test("rename runs in the canvas, everything else through the relay")
    func routing() {
        #expect(MenuCommand.rename.routing == .canvas("rename"))
        #expect(MenuCommand.allCases.filter { $0 != .rename }.allSatisfy { $0.routing == .relay })
    }

    @Test("⌘? is the system Help item's showHelp:, and the bare ? stays the keyboard map's")
    func helpKeys() {
        // Only Sereno Help rides on a standard action; the App keeps the system item that sends it, the one item
        // macOS lets own ⇧⌘/ over "Show Help menu".
        #expect(MenuCommand.allCases.filter { $0.standardAction != nil } == [.openDocs])
        #expect(MenuCommand.openDocs.standardAction == "showHelp:")
        #expect(MenuCommand.openDocs.shortcut == KeyShortcut("?", .command))
        // No other command claims ? at any modifiers, and Keyboard Shortcuts' item has no key: the bare ? is the
        // shell's hidden key command, which a ⌘ press never matches.
        #expect(MenuCommand.allCases.filter { $0.shortcut?.input == "?" || $0.shortcut?.input == "/" } == [.openDocs])
        #expect(MenuCommand.keyboardShortcuts.shortcut == nil)
        #expect(MenuCommand.openDocs.inPalette)
    }

    @Test("toggles are the View menu's checkmarks")
    func toggles() {
        let toggles = MenuCommand.allCases.filter(\.isToggle)
        #expect(Set(toggles) == [
            .toggleGrid, .toggleSnap, .toggleMinimap, .themeSystem, .themeLight, .themeDark,
        ])
    }

    @Test("the help overlay lists every menu shortcut")
    func keyboardMapCoversMenu() {
        let text = KeyboardMap.entries.map(\.keys).joined(separator: " ")
        for command in MenuCommand.allCases {
            guard let shortcut = command.shortcut else { continue }
            #expect(text.contains(shortcut.display), "missing \(shortcut.display)")
        }
    }

    @Test("the keyboard map splits into two balanced columns without losing rows")
    func columns() {
        let columns = KeyboardMap.columns
        #expect(columns.left.count + columns.right.count == KeyboardMap.entries.count)
        #expect(abs(columns.left.count - columns.right.count) <= 1)
        #expect(KeyboardMap.entries.contains { $0.keys == "⌫ / ⇧⌫" })
    }

    @Test("the help overlay lists the HTTP Request inspector's tab keys (D-138)")
    func inspectorTabKeys() {
        let entry = KeyboardMap.entries.first { $0.keys == "⌘⌥← / ⌘⌥→" }
        #expect(entry?.action == "Switch inspector tab (HTTP Request)")
        #expect(entry?.command == nil, "a view key, not a menu item")
    }

    @Test("shortcut glyphs follow DESIGN §7: ⌘ first, then ⌃ ⇧ ⌥")
    func glyphs() {
        #expect(KeyShortcut("a", [.command, .shift, .option, .control]).display == "⌘⌃⇧⌥A")
        #expect(KeyShortcut("=", glyph: "+").display == "⌘+")
    }
}

@Suite("Menu relay")
@MainActor
struct MenuRelayTests {
    @Test("perform runs the bound action and reports it")
    func dispatch() {
        let relay = MenuActionRelay()
        var runs = 0
        relay.install([.runFlow: MenuBinding { runs += 1 }])
        #expect(relay.perform(.runFlow))
        #expect(runs == 1)
    }

    @Test("an unbound command does nothing and is disabled")
    func unbound() {
        let relay = MenuActionRelay()
        #expect(!relay.perform(.save))
        #expect(!relay.isEnabled(.save))
        #expect(!relay.isRegistered(.save))
    }

    @Test("a disabled binding is not performed")
    func disabled() {
        let relay = MenuActionRelay()
        var runs = 0
        relay.install([.duplicate: MenuBinding(isEnabled: { false }, perform: { runs += 1 })])
        #expect(!relay.perform(.duplicate))
        #expect(runs == 0)
        #expect(!relay.isEnabled(.duplicate))
    }

    @Test("checked state is read live and defaults to unchecked")
    func checked() {
        let relay = MenuActionRelay()
        var on = false
        relay.install([
            .toggleGrid: MenuBinding(isChecked: { on }, perform: { on.toggle() }),
            .toggleSnap: MenuBinding {},
        ])
        #expect(!relay.isChecked(.toggleGrid))
        relay.perform(.toggleGrid)
        #expect(relay.isChecked(.toggleGrid))
        #expect(!relay.isChecked(.toggleSnap))
    }

    @Test("install replaces earlier bindings and removeAll clears them")
    func replace() {
        let relay = MenuActionRelay()
        relay.install([.save: MenuBinding {}])
        relay.install([.newFlow: MenuBinding {}])
        #expect(!relay.isRegistered(.save))
        #expect(relay.isRegistered(.newFlow))
        relay.removeAll()
        #expect(!relay.isRegistered(.newFlow))
    }
}

@Suite("Shell menu bindings")
@MainActor
struct ShellMenuBindingsTests {
    struct Shell {
        let model: AppModel
        let document: EditorDocument
        let relay: MenuActionRelay
        let launcher: PaletteLauncher
    }

    /// A model with `flow` open and a relay carrying the shell's bindings.
    private func makeShell(_ flow: Flow = PaletteFixture.diamond()) throws -> Shell {
        let model = try AppModel(
            runtime: UITest.runtime(), defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil
        )
        model.flows = [flow]
        model.open(flow.id)
        let document = try #require(model.document)
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        return Shell(model: model, document: document, relay: relay, launcher: model.palette)
    }

    @Test("Flow commands are disabled without an open Flow, the global ones stay on")
    func noDocument() throws {
        let model = try AppModel(runtime: UITest.runtime(), defaults: UITest.defaults(), autosaveDelay: nil)
        let relay = MenuActionRelay()
        relay.install(ShellMenuBindings.make(model: model))
        #expect(!relay.isEnabled(.save))
        #expect(!relay.isEnabled(.runFlow))
        #expect(!relay.isEnabled(.autoLayout))
        #expect(relay.isEnabled(.newFlow))
        #expect(relay.isEnabled(.settings))
        #expect(relay.isEnabled(.toggleSidebar))
        #expect(relay.isEnabled(.keyboardShortcuts))
    }

    @Test("every relayed command is bound")
    func allBound() throws {
        let shell = try makeShell()
        let relay = shell.relay
        for command in MenuCommand.allCases where command.routing == .relay {
            #expect(relay.isRegistered(command), "\(command) has no binding")
        }
    }

    @Test("Duplicate needs a selection and stands down while a field is editing")
    func duplicateRules() throws {
        let shell = try makeShell()
        let model = shell.model
        let document = shell.document
        let relay = shell.relay
        #expect(!relay.isEnabled(.duplicate))
        document.setSelection(["a"])
        #expect(relay.isEnabled(.duplicate))
        model.isEditingText = true
        #expect(!relay.isEnabled(.duplicate))
        #expect(!relay.isEnabled(.toggleEnabled))
        model.isEditingText = false
        relay.perform(.duplicate)
        #expect(document.flow.actions.count == 5)
    }

    @Test("Enable/Disable flips the selection, and is off while the palette is open")
    func toggleEnabled() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        document.setSelection(["b"])
        relay.perform(.toggleEnabled)
        #expect(document.flow.action("b")?.enabled == false)
        relay.perform(.toggleEnabled)
        #expect(document.flow.action("b")?.enabled == true)
        document.paletteRequest = PaletteRequest()
        #expect(!relay.isEnabled(.toggleEnabled))
    }

    @Test("Test Selected Action needs exactly one node selected")
    func actionRule() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        #expect(!relay.isEnabled(.testAction))
        document.setSelection(["a", "b"])
        #expect(!relay.isEnabled(.testAction))
        document.setSelection(["a"])
        #expect(relay.isEnabled(.testAction))
    }

    @Test("Set as Flow Return toggles the return action")
    func setReturn() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        document.setSelection(["d"])
        relay.perform(.setAsReturn)
        #expect(document.flow.returnAction == "d")
        relay.perform(.setAsReturn)
        #expect(document.flow.returnAction == nil)
    }

    @Test("⌘F is the sidebar's while the sidebar has focus, ⌘⇧F is not")
    func findRules() throws {
        let shell = try makeShell()
        let model = shell.model
        let relay = shell.relay
        #expect(relay.isEnabled(.findInFlow))
        model.sidebarActive = true
        #expect(!relay.isEnabled(.findInFlow))
        #expect(relay.isEnabled(.findAcrossFlows))
    }

    @Test("palette commands open the palette in the requested mode")
    func paletteLaunch() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        let launcher = shell.launcher
        relay.perform(.findInFlow)
        #expect(document.paletteRequest != nil)
        #expect(launcher.requestedMode == .findInFlow)
        relay.perform(.findAcrossFlows)
        #expect(launcher.requestedMode == .findAcrossFlows)
        document.paletteRequest = nil
        _ = launcher.consume()
        relay.perform(.commandPalette)
        #expect(launcher.requestedMode == .commands)
    }

    @Test("Keyboard Shortcuts shows the help sheet")
    func help() throws {
        let shell = try makeShell()
        let relay = shell.relay
        let launcher = shell.launcher
        relay.perform(.keyboardShortcuts)
        #expect(launcher.isHelpPresented)
    }

    @Test("pane toggles and zoom reach the model and the document")
    func panesAndZoom() throws {
        let shell = try makeShell()
        let model = shell.model
        let document = shell.document
        let relay = shell.relay
        let collapsed = model.layout.sidebarCollapsed
        relay.perform(.toggleSidebar)
        #expect(model.layout.sidebarCollapsed != collapsed)
        relay.perform(.fit)
        #expect(document.zoomRequest?.command == .fit)
        relay.perform(.zoomOut)
        #expect(document.zoomRequest?.command == .zoomOut)
        relay.perform(.actualSize)
        #expect(document.zoomRequest?.command == .actualSize)
    }

    @Test("theme items are checkmarks that follow the model")
    func theme() throws {
        let shell = try makeShell()
        let model = shell.model
        let relay = shell.relay
        #expect(relay.isChecked(.themeSystem))
        relay.perform(.themeDark)
        #expect(model.theme == .dark)
        #expect(relay.isChecked(.themeDark))
        #expect(!relay.isChecked(.themeSystem))
    }

    @Test("View toggles flip the persisted canvas options and reflect them")
    func canvasToggles() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        #expect(relay.isChecked(.toggleGrid))
        relay.perform(.toggleGrid)
        relay.perform(.toggleSnap)
        relay.perform(.toggleMinimap)
        #expect(!relay.isChecked(.toggleGrid))
        #expect(!relay.isChecked(.toggleSnap))
        #expect(!relay.isChecked(.toggleMinimap))
        #expect(document.storedCanvasOptions?.showGrid == false)
        relay.perform(.toggleGrid)
        #expect(relay.isChecked(.toggleGrid))
    }

    @Test("File › Import… / Export… serve Flows and dashboards (D-127)")
    func importExportTitles() {
        #expect(MenuCommand.importFlow.title == "Import…")
        #expect(MenuCommand.exportFlow.title == "Export…")
    }

    @Test("Export… exports the open Flow in Flows and the open dashboard in Dashboards, never the list page (D-127)")
    func exportFollowsTheSection() async throws {
        let shell = try makeShell()
        let model = shell.model
        let relay = shell.relay
        #expect(relay.isEnabled(.exportFlow), "Flows with a Flow open")
        let store = InMemoryDashboardStore(dashboards: [Dashboard.automationHealth()])
        let section = model.dashboardModel { DashboardModel(store: store, autosaveDelay: nil) }
        model.selectedSection = .dashboards
        #expect(!relay.isEnabled(.exportFlow), "the list page has nothing open, even with a Flow open in Flows")
        model.openDashboard(Dashboard.automationHealthSlug)
        #expect(!relay.isEnabled(.exportFlow), "still loading")
        await section.open(slug: Dashboard.automationHealthSlug)
        #expect(relay.isEnabled(.exportFlow))
        relay.perform(.exportFlow)
        try await UITest.waitUntil("the dashboard export") { model.pendingExport != nil }
        let export = try #require(model.pendingExport)
        #expect(export.filename == "automation_health.dashboard.json")
        let decoded = try DashboardExportDocument.decode(export.data)
        #expect(decoded.dashboard == section.document?.dashboard, "the stored dashboard, time range and ids kept")
    }

    @Test("Auto-layout through the menu is one undo entry")
    func autoLayoutUndo() throws {
        let shell = try makeShell()
        let document = shell.document
        let relay = shell.relay
        let before = document.flow
        relay.perform(.autoLayout)
        #expect(document.flow != before)
        #expect(document.undoStack.undoCount == 1)
        document.undo()
        #expect(document.flow.actions.map(\.position) == before.actions.map(\.position))
    }
}

@Suite("Editor document — palette additions")
@MainActor
struct EditorDocumentPaletteTests {
    @Test("canvas options persist under ui.canvas.options and read back")
    func optionsPersist() throws {
        let defaults = try UITest.defaults()
        let document = try UITest.document(defaults: defaults)
        #expect(document.storedCanvasOptions == nil)
        var options = CanvasOptions()
        options.showGrid = false
        options.snapToGrid = false
        document.optionsChanged(options)
        #expect(defaults.data(forKey: "ui.canvas.options") != nil)
        let reopened = try UITest.document(defaults: defaults)
        #expect(reopened.storedCanvasOptions == options)
        #expect(reopened.canvasOptions.showMinimap)
    }

    @Test("an options change bumps the version the canvas observes")
    func optionsVersion() throws {
        let document = try UITest.document()
        #expect(document.canvasOptionsVersion == 0)
        document.toggleCanvasOption(\.showMinimap)
        #expect(document.canvasOptionsVersion == 1)
        document.toggleCanvasOption(\.showMinimap)
        #expect(document.canvasOptionsVersion == 2)
        #expect(document.canvasOptions.showMinimap)
    }

    @Test("select-and-centre selects the node and sets a centre request with an increasing token")
    func centre() throws {
        let document = try UITest.document()
        #expect(document.centerRequest == nil)
        document.select(andCenter: "lamp")
        #expect(document.selection == ["lamp"])
        #expect(document.centerRequest == CenterRequest(slug: "lamp", token: 1))
        document.select(andCenter: "lamp")
        #expect(document.centerRequest?.token == 2)
        document.select(andCenter: "motion")
        #expect(document.centerRequest == CenterRequest(slug: "motion", token: 3))
    }

    @Test("autoLayout uses the selection when two or more nodes are selected, else the Flow")
    func autoLayoutTargets() throws {
        let document = try UITest.document(PaletteFixture.diamond())
        document.setSelection(["b", "c"])
        document.autoLayout(nil)
        #expect(document.flow.action("a")?.position == Point(x: 400, y: 10))
        #expect(document.flow.action("b")?.position.y == document.flow.action("c")?.position.y)
        document.setSelection(["a"])
        document.autoLayout(nil)
        #expect(document.flow.action("a")?.position != Point(x: 400, y: 10))
    }

    @Test("the contract's new members default sensibly for hosts that ignore them")
    func contractDefaults() {
        let host = CanvasPreviewHost(flow: PaletteFixture.diamond())
        #expect(host.storedCanvasOptions == nil)
        #expect(host.lastRunStatus.isEmpty)
        #expect(host.selectedEdge == nil)
        host.optionsChanged(CanvasOptions())
        host.autoLayout(nil)
        // The preview host implements edge selection since task 6.14e (CanvasEdgeSelectionTests).
        #expect(host.selectedEdge == nil)
    }
}
