// MenuCommand — every command the menu bar, the ⌘K palette's Commands group and the help overlay share (DESIGN
// §7). UIKit-free: the App's `UIMenuBuilder` reads `MenuModel` and the tests check it on macOS.

import Foundation

/// A shortcut as a `UIKeyCommand` takes it, with the glyph string the palette and help overlay show.
public struct KeyShortcut: Sendable, Hashable {
    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    /// The `UIKeyCommand.input` (`"n"`, `"="`, `","`).
    public let input: String
    public let modifiers: Modifiers
    /// What the user reads when the key is not the input itself (`"+"` for `=`).
    private let glyph: String?

    public init(_ input: String, _ modifiers: Modifiers = .command, glyph: String? = nil) {
        self.input = input
        self.modifiers = modifiers
        self.glyph = glyph
    }

    /// `⌘⇧E`, `⇧⌥L`, `⌘+`: the spelling DESIGN §7 uses — ⌘ first when present, then ⌃ ⇧ ⌥.
    public var display: String {
        var text = ""
        if modifiers.contains(.command) {
            text += "⌘"
        }
        if modifiers.contains(.control) {
            text += "⌃"
        }
        if modifiers.contains(.shift) {
            text += "⇧"
        }
        if modifiers.contains(.option) {
            text += "⌥"
        }
        return text + (glyph ?? input.uppercased())
    }
}

/// A command the menu bar offers. The shortcut is the DESIGN §7 binding; `routing` says who runs it.
public enum MenuCommand: String, Sendable, Hashable, CaseIterable {
    /// File
    case newFlow, save, importFlow, exportFlow, duplicateToHome, closeFlow
    /// Edit
    case duplicate, rename, toggleEnabled
    /// Flow
    case runFlow, testAction, autoLayout, setAsReturn, commandPalette, findInFlow, findAcrossFlows
    // View
    /// Back / Forward across the window (D-101).
    case back, forward
    case toggleSidebar, toggleInspector, toggleDrawer, zoomIn, zoomOut, fit, actualSize
    case toggleGrid, toggleSnap, toggleMinimap
    // View › Dashboards (D-63, D-72, D-73; no Edit Layout item since D-125)
    case dashboardsSection, addDashboard, addPanel, refreshDashboard
    case themeSystem, themeLight, themeDark
    // Application and Help
    /// Help › Sereno Help (⌘?): opens the Docs section (D-172).
    case settings, openDocs, keyboardShortcuts

    public enum Routing: Sendable, Hashable {
        /// Through `MenuActionRelay` to the shell.
        case relay
        /// Through the responder chain to the canvas (`CanvasContainerView.performCanvasCommand(_:)`, tagged
        /// with the associated value): the canvas owns the inline editor.
        case canvas(String)
    }

    public var routing: Routing {
        switch self {
        case .rename: .canvas("rename")
        default: .relay
        }
    }

    /// The standard responder action a command rides on instead of a relay key command, when the system's own
    /// menu item carries it. Sereno Help is the system Help item (`showHelp:`, ⌘?): macOS gives ⇧⌘/ to "Show Help
    /// menu" (the Help menu's search field) unless the Help menu's standard item owns the key, so a custom
    /// `UIKeyCommand` for ⌘? never fires. The App keeps that item and implements `showHelp(_:)`, which relays here.
    public var standardAction: String? {
        switch self {
        case .openDocs: "showHelp:"
        default: nil
        }
    }

    public var title: String {
        switch self {
        case .newFlow: "Add Flow"
        case .save: "Save"
        // D-127: one item each for Flows and dashboards. The menu bar is built once from `MenuModel`, so a title
        // cannot follow the section, and two items cannot share ⌘⇧I / ⌘⇧E.
        case .importFlow: "Import…"
        case .exportFlow: "Export…"
        case .duplicateToHome: "Duplicate to Home…"
        case .closeFlow: "Close Flow"
        case .duplicate: "Duplicate"
        case .rename: "Rename"
        case .toggleEnabled: "Enable or Disable"
        case .runFlow: "Run Flow"
        case .testAction: "Test Selected Action"
        case .autoLayout: "Auto-layout"
        case .setAsReturn: "Set as Flow Return"
        case .commandPalette: "Command Palette…"
        case .findInFlow: "Find in Flow…"
        case .findAcrossFlows: "Find Across Flows…"
        case .back: "Back"
        case .forward: "Forward"
        case .toggleSidebar: "Toggle Sidebar"
        case .toggleInspector: "Toggle Inspector"
        case .toggleDrawer: "Toggle Runs Drawer"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .fit: "Fit to Screen"
        case .actualSize: "Actual Size"
        case .toggleGrid: "Show Grid"
        case .toggleSnap: "Snap to Grid"
        case .toggleMinimap: "Show Minimap"
        case .dashboardsSection: "Dashboards"
        case .addDashboard: "Add Dashboard…"
        case .addPanel: "Add Panel…"
        case .refreshDashboard: "Refresh Dashboard"
        case .themeSystem: "System"
        case .themeLight: "Light"
        case .themeDark: "Dark"
        case .settings: "Settings…"
        case .openDocs: "Sereno Help"
        case .keyboardShortcuts: "Keyboard Shortcuts"
        }
    }

    /// The ⌘K palette's words for the command where they differ from the menu's (D-172: "Open Docs").
    public var paletteTitle: String {
        switch self {
        case .openDocs: "Open Docs"
        default: title
        }
    }

    /// DESIGN §7 (menu items for `⌘?` and the palette hint for `?` share the help command).
    public var shortcut: KeyShortcut? {
        switch self {
        case .newFlow: KeyShortcut("n")
        case .save: KeyShortcut("s")
        case .importFlow: KeyShortcut("i", [.command, .shift])
        case .exportFlow: KeyShortcut("e", [.command, .shift])
        case .duplicate: KeyShortcut("d")
        case .rename: KeyShortcut("l")
        case .toggleEnabled: KeyShortcut("e")
        case .runFlow: KeyShortcut("r")
        case .testAction: KeyShortcut("r", [.command, .shift])
        case .autoLayout: KeyShortcut("l", [.shift, .option])
        case .commandPalette: KeyShortcut("k")
        case .findInFlow: KeyShortcut("f")
        case .findAcrossFlows: KeyShortcut("f", [.command, .shift])
        case .back: KeyShortcut("[")
        case .forward: KeyShortcut("]")
        case .toggleSidebar: KeyShortcut("1")
        case .toggleInspector: KeyShortcut("2")
        case .toggleDrawer: KeyShortcut("3")
        case .zoomIn: KeyShortcut("=", glyph: "+")
        case .zoomOut: KeyShortcut("-", glyph: "−")
        case .fit: KeyShortcut("0")
        case .actualSize: KeyShortcut("0", [.command, .shift])
        case .dashboardsSection: KeyShortcut("5")
        // ⌘N stays Add Flow: a menu key equivalent cannot change owner per section (D-73).
        case .addDashboard: KeyShortcut("n", [.command, .shift])
        case .addPanel: KeyShortcut("n", [.command, .option])
        case .refreshDashboard: KeyShortcut("r", [.command, .option])
        case .settings: KeyShortcut(",")
        // D-172: ⌘? is Sereno Help; the keyboard map keeps the bare "?" (`ShellKeyCommands`), which a menu item
        // cannot hold without taking the key from text fields, so its menu item carries no key equivalent. The
        // ⌘? item itself is the system's Help item (`standardAction`); this value is what the palette and map show.
        case .openDocs: KeyShortcut("?")
        case .closeFlow, .keyboardShortcuts, .duplicateToHome, .setAsReturn, .toggleGrid, .toggleSnap, .toggleMinimap,
             .themeSystem, .themeLight, .themeDark: nil
        }
    }

    /// Checkmark items reflect state (View menu).
    public var isToggle: Bool {
        switch self {
        case .toggleGrid, .toggleSnap, .toggleMinimap, .themeSystem, .themeLight, .themeDark: true
        default: false
        }
    }

    /// Whether the ⌘K palette's Commands group lists it.
    public var inPalette: Bool {
        switch self {
        // Back and Forward are off while the palette is up (D-101), so it does not list them.
        case .commandPalette, .rename, .back, .forward: false
        default: routing == .relay
        }
    }
}

/// The macOS menus the app adds (system menus keep their standard items: Undo/Redo, Cut/Copy/Paste, Select All
/// and Delete go through the responder chain so text fields and the canvas receive them).
public enum MenuModel {
    public enum Item: Sendable, Hashable {
        case command(MenuCommand)
        case separator
        case submenu(String, [MenuCommand])
    }

    public struct Menu: Sendable, Hashable {
        public let title: String
        public let items: [Item]
    }

    public static let file = Menu(title: "File", items: [
        .command(.newFlow), .command(.save), .command(.importFlow), .command(.exportFlow),
        .command(.duplicateToHome), .separator, .command(.closeFlow),
    ])

    public static let edit = Menu(title: "Edit", items: [
        .command(.duplicate), .command(.rename), .command(.toggleEnabled),
    ])

    public static let flow = Menu(title: "Flow", items: [
        .command(.runFlow), .command(.testAction), .separator,
        .command(.autoLayout), .command(.setAsReturn), .separator,
        .command(.commandPalette), .command(.findInFlow), .command(.findAcrossFlows),
    ])

    public static let view = Menu(title: "View", items: [
        .command(.back), .command(.forward), .separator,
        .command(.toggleSidebar), .command(.toggleInspector), .command(.toggleDrawer), .separator,
        .command(.dashboardsSection), .command(.addDashboard), .command(.addPanel), .command(.refreshDashboard),
        .separator,
        .command(.zoomIn), .command(.zoomOut), .command(.fit), .command(.actualSize), .separator,
        .command(.toggleGrid), .command(.toggleSnap), .command(.toggleMinimap), .separator,
        .submenu("Theme", [.themeSystem, .themeLight, .themeDark]),
    ])

    public static let help = Menu(title: "Help", items: [.command(.openDocs), .command(.keyboardShortcuts)])

    /// Menus in bar order, with the application menu's Settings item.
    public static let menus: [Menu] = [file, edit, flow, view, help]
    public static let application = Menu(title: "Sereno", items: [.command(.settings)])

    /// Every command the menus carry, in order.
    public static var commands: [MenuCommand] {
        (menus + [application]).flatMap { menu in
            menu.items.flatMap { item -> [MenuCommand] in
                switch item {
                case let .command(command): [command]
                case let .submenu(_, commands): commands
                case .separator: []
                }
            }
        }
    }
}
