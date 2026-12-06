// KeyboardMap — the DESIGN §7 keyboard map as data: the help overlay's two columns, and the check that every
// menu command's shortcut is listed.

import Foundation

public enum KeyboardMap {
    public struct Entry: Sendable, Hashable {
        public let keys: String
        public let action: String
        /// The menu command it triggers, when the menu carries it.
        public let command: MenuCommand?
    }

    /// DESIGN §7, row by row: the left column first, then the right.
    public static let entries: [Entry] = {
        func entry(_ command: MenuCommand, _ action: String) -> Entry {
            Entry(keys: command.shortcut?.display ?? "", action: action, command: command)
        }
        func plain(_ keys: String, _ action: String) -> Entry {
            Entry(keys: keys, action: action, command: nil)
        }
        return [
            entry(.commandPalette, "Command palette / add action"),
            entry(.newFlow, "Add Flow"),
            entry(.save, "Save: bump version + snapshot"),
            entry(.runFlow, "Run Flow now"),
            entry(.testAction, "Test selected action with last event"),
            entry(.toggleEnabled, "Enable/disable selected"),
            entry(.toggleDrawer, "Toggle runs drawer"),
            plain("⌘[ / ⌘]", "Back / forward (also the mouse's side buttons)"),
            plain("⇧⌘[ / ⇧⌘]", "Previous / next device on a device page"),
            plain("⌘1 / ⌘2", "Toggle sidebar / inspector"),
            plain("⌘⌃1 … ⌘⌃9", "Show the first nine homes (with more than one home)"),
            plain("⌘F / ⌘⇧F", "Find in Flow / across Flows"),
            entry(.rename, "Rename selected node"),
            plain("↩", "Focus inspector for selection"),
            plain("⎋", "Deselect / close palette or menu / leave field"),
            plain("⇥ / ⇧⇥", "Next / previous node in graph order"),
            plain("⌘↑ / ⌘↓", "Jump upstream / downstream"),
            plain("⌘⌥← / ⌘⌥→", "Switch inspector tab (HTTP Request)"),
            plain("⌘A", "Select all"),
            entry(.duplicate, "Duplicate"),
            plain("⌘C / ⌘X / ⌘V", "Copy / cut / paste as JSON"),
            plain("⌘Z / ⇧⌘Z", "Undo / redo"),
            plain("⌫ / ⇧⌫", "Delete, reconnect through / keep gap"),
            plain("↑↓←→ / ⇧", "Nudge 1 pt / 10 pt"),
            plain("⌘+ / ⌘−", "Zoom in / out"),
            plain("⌘0 / ⌘⇧0", "Fit to screen / 100%"),
            entry(.autoLayout, "Auto-layout"),
            plain("Space+drag", "Pan"),
            plain("⌥+drag node", "Ignore snap"),
            plain("⌥+drag port", "New connected node via palette"),
            entry(.importFlow, "Import a Flow or dashboard"),
            entry(.exportFlow, "Export the open Flow or dashboard"),
            plain("⌘V", "On the Flows or Dashboards list: import a pasted document"),
            entry(.settings, "Settings"),
            entry(.dashboardsSection, "Show Dashboards"),
            entry(.addDashboard, "Add dashboard"),
            entry(.addPanel, "Add panel to the dashboard"),
            entry(.refreshDashboard, "Refresh dashboard panels"),
            plain("↑↓←→ / ⇧↑↓←→", "Move / resize selected panel one cell"),
            entry(.openDocs, "Open Docs (Sereno Help)"),
            Entry(keys: "?", action: "Show this keyboard map", command: .keyboardShortcuts),
        ]
    }()

    /// The two columns, filled top to bottom.
    public static var columns: (left: [Entry], right: [Entry]) {
        let half = (entries.count + 1) / 2
        return (Array(entries.prefix(half)), Array(entries.dropFirst(half)))
    }
}
