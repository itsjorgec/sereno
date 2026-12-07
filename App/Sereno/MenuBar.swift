// MenuBar.swift — the menu bar (DESIGN §7: "all shortcuts also appear in the menu bar via UIMenuBuilder", task
// 6.13). Thin on purpose: FlowUI's `MenuModel` says what the menus hold, `MenuActionRelay` runs the commands in
// the shell and answers enabled/checked, this file only turns the model into `UIMenu`s.
//
// Ownership of editing keys: Cut/Copy/Paste/Select All/Undo/Redo stay the system Edit menu's standard items, which
// travel the responder chain, so a text field takes them while it is first responder and otherwise the canvas
// does (`CanvasContainerView`). ⌫ is the canvas's (priority key command + `delete:`); no menu item carries it, so
// it never fires twice and never steals a text field's delete.

import FlowUI
import UIKit

@MainActor
enum MenuBar {
    /// A relayed command's `UIKeyCommand` action. Not `performMenuCommand:`: the canvas container answers that one.
    static let relayAction = #selector(AppDelegate.performShellCommand(_:))
    /// The canvas container's key-command entry point (`CanvasContainerView.performCanvasCommand(_:)`).
    static let canvasAction = Selector(("performCanvasCommand:"))

    static func build(with builder: any UIMenuBuilder) {
        guard builder.system == UIMenuSystem.main else { return }
        // The system's New Window and Find items would shadow ⌘N and ⌘F.
        builder.remove(menu: .newScene)
        builder.remove(menu: .find)

        builder.insertChild(menu(MenuModel.file), atStartOfMenu: .file)
        builder.insertChild(menu(MenuModel.edit), atEndOfMenu: .edit)
        builder.insertSibling(UIMenu(
            title: MenuModel.flow.title, children: elements(MenuModel.flow)
        ), afterMenu: .edit)
        builder.insertChild(menu(MenuModel.view), atEndOfMenu: .view)
        // D-172: our "Sereno Help" (⌘?, opens the Docs section) replaces the system item of the same name, which had
        // no Help Book behind it; Keyboard Shortcuts follows it. The menu keeps the system's search field.
        // D-172: Help is Sereno Help (⌘?, opens Docs), then Keyboard Shortcuts. Sereno Help is the system's own
        // `showHelp:` item, kept as it is: macOS hands ⇧⌘/ to "Show Help menu" (the search field) unless the
        // standard Help item owns the key, so a relay `UIKeyCommand` for ⌘? never fired. `AppDelegate.showHelp(_:)`
        // takes the action (no UIKit or SwiftUI responder implements it, so it reaches the delegate before
        // NSApplication's "Help isn't available") and relays `.openDocs`.
        if let help = builder.menu(for: .help) {
            let children = MenuModel.help.items.commands.map { command -> UIMenuElement in
                guard let raw = command.standardAction else { return uiCommand(command) }
                return standardItem(Selector(raw), in: help.children) ?? standardFallback(command, action: raw)
            }
            builder.replace(menu: .help, with: help.replacingChildren(children))
        }
        if builder.menu(for: .preferences) != nil {
            builder.replace(menu: .preferences, with: menu(MenuModel.application))
        } else {
            builder.insertChild(menu(MenuModel.application), atStartOfMenu: .application)
        }
    }

    /// Enabled and checkmark state, asked each time a menu opens or a key equivalent is tried.
    static func validate(_ command: UICommand) {
        guard let raw = command.propertyList as? String, let model = MenuCommand(rawValue: raw),
              model.routing == .relay
        else { return }
        let relay = MenuActionRelay.shared
        if relay.isEnabled(model) {
            command.attributes.remove(.disabled)
        } else {
            command.attributes.insert(.disabled)
        }
        if model.isToggle {
            command.state = relay.isChecked(model) ? .on : .off
        }
    }

    static func perform(_ command: UICommand) {
        guard let raw = command.propertyList as? String, let model = MenuCommand(rawValue: raw) else { return }
        MenuActionRelay.shared.perform(model)
    }

    // MARK: Model to UIKit

    private static func menu(_ model: MenuModel.Menu) -> UIMenu {
        UIMenu(title: "", options: .displayInline, children: elements(model))
    }

    /// Items between separators become inline groups, as `UIMenu` has no separator element.
    private static func elements(_ model: MenuModel.Menu) -> [UIMenuElement] {
        var groups: [[UIMenuElement]] = [[]]
        for item in model.items {
            switch item {
            case let .command(command): groups[groups.count - 1].append(uiCommand(command))
            case let .submenu(title, commands):
                groups[groups.count - 1].append(UIMenu(title: title, children: commands.map(uiCommand)))
            case .separator: groups.append([])
            }
        }
        return groups.filter { !$0.isEmpty }.map { UIMenu(title: "", options: .displayInline, children: $0) }
    }

    /// The system's menu element that sends `action` (the Help menu's "Sereno Help"), searched through inline groups.
    private static func standardItem(_ action: Selector, in elements: [UIMenuElement]) -> UIMenuElement? {
        for element in elements {
            if let command = element as? UICommand, command.action == action {
                return command
            }
            if let menu = element as? UIMenu, let found = standardItem(action, in: menu.children) {
                return found
            }
        }
        return nil
    }

    /// Used only when the system menu has no such item: the same action and key, under our title.
    private static func standardFallback(_ command: MenuCommand, action: String) -> UICommand {
        guard let shortcut = command.shortcut else {
            return UICommand(title: command.title, action: Selector(action))
        }
        return UIKeyCommand(
            title: command.title, action: Selector(action), input: shortcut.input,
            modifierFlags: flags(shortcut.modifiers)
        )
    }

    private static func uiCommand(_ command: MenuCommand) -> UICommand {
        let action: Selector
        let tag: String
        switch command.routing {
        case .relay:
            action = relayAction
            tag = command.rawValue
        case let .canvas(name):
            action = canvasAction
            tag = name
        }
        guard let shortcut = command.shortcut else {
            return UICommand(title: command.title, action: action, propertyList: tag)
        }
        return UIKeyCommand(
            title: command.title,
            action: action,
            input: shortcut.input,
            modifierFlags: flags(shortcut.modifiers),
            propertyList: tag
        )
    }

    private static func flags(_ modifiers: KeyShortcut.Modifiers) -> UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.command) {
            flags.insert(.command)
        }
        if modifiers.contains(.shift) {
            flags.insert(.shift)
        }
        if modifiers.contains(.option) {
            flags.insert(.alternate)
        }
        if modifiers.contains(.control) {
            flags.insert(.control)
        }
        return flags
    }
}

private extension [MenuModel.Item] {
    /// The commands among the items, in order.
    var commands: [MenuCommand] {
        compactMap { item in
            if case let .command(command) = item {
                command
            } else {
                nil
            }
        }
    }
}
