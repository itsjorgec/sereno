// StatusItemController.swift — the menu-bar status item (D-41, ADR 0028 §3).
//
// The menu: a disabled summary line · Open Sereno · Run Flow ▸ · Settings… · — · Quit Sereno. Every action goes
// to the host through `MacBridgeDelegate`; this file holds no app state beyond what the host last pushed.

import AppKit
import Foundation
import os

@MainActor
final class StatusItemController: NSObject {
    private static let logger = Logger(subsystem: "sereno.macosbridge", category: "status-item")
    /// The app symbol (template-rendered, so the menu bar tints it light or dark).
    static let symbolName = "lamp.ceiling"

    weak var delegate: (any MacBridgeDelegate)?

    private var item: NSStatusItem?
    /// System appearance changes (`AppleInterfaceThemeChangedNotification`); the item re-reads the global default.
    private var appearanceObserver: (any NSObjectProtocol)?
    private var summary = "Starting…"
    private var state = "ok"
    private var flows: [(id: String, name: String)] = []

    var isVisible: Bool {
        item != nil
    }

    func setVisible(_ visible: Bool) {
        if visible, item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = Self.symbolImage()
            item.button?.toolTip = "Sereno"
            item.menu = makeMenu()
            self.item = item
            applyTint()
            applyAppearance()
            observeAppearance()
            let forced = NSApplication.shared.appearance?.name.rawValue ?? "nil"
            Self.logger.notice("status item created appAppearance=\(forced, privacy: .public)")
        } else if !visible, let item {
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
            Self.logger.notice("status item removed")
        }
    }

    func setSummary(_ text: String, state: String) {
        summary = text
        self.state = state
        applyTint()
        item?.menu = makeMenu()
    }

    func setFlows(_ flows: [[String: String]]) {
        self.flows = flows.compactMap { entry in
            guard let id = entry["id"], let name = entry["name"] else { return nil }
            return (id, name)
        }
        item?.menu = makeMenu()
    }

    // MARK: Appearance

    /// The Catalyst host pins `NSApp.appearance` to the window's interface style, so a template image in the menu
    /// bar would follow the app theme instead of the menu bar. The button takes the system appearance explicitly,
    /// read from the global `AppleInterfaceStyle` default (`"Dark"` or absent), so the glyph is white on a dark
    /// menu bar and black on a light one whatever the app theme is.
    private func applyAppearance() {
        let style = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"]
        let dark = (style as? String) == "Dark"
        item?.button?.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    private func observeAppearance() {
        guard appearanceObserver == nil else { return }
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyAppearance() }
        }
    }

    // MARK: Building

    /// The Sereno mark as a template (`Resources/StatusItem.png` + `@2x`, cut from `docs/brand/sereno-mark-mono.svg`);
    /// the SF Symbol stands in if the resource is missing.
    private static func symbolImage() -> NSImage? {
        let image = Bundle(for: StatusItemController.self).image(forResource: "StatusItem")
            ?? NSImage(systemSymbolName: symbolName, accessibilityDescription: "Sereno")
        image?.accessibilityDescription = "Sereno"
        image?.isTemplate = true
        return image
    }

    /// Template images take `contentTintColor`; `nil` keeps the menu bar's own colour for `"ok"`.
    private func applyTint() {
        switch state {
        case "warning": item?.button?.contentTintColor = .systemOrange
        case "danger": item?.button?.contentTintColor = .systemRed
        default: item?.button?.contentTintColor = nil
        }
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu(title: "Sereno")
        menu.autoenablesItems = false
        let summaryItem = NSMenuItem(title: summary, action: nil, keyEquivalent: "")
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)
        menu.addItem(.separator())
        menu.addItem(actionItem("Open Sereno", #selector(openRequested)))
        let run = NSMenuItem(title: "Run Flow", action: nil, keyEquivalent: "")
        run.submenu = makeFlowsMenu()
        menu.addItem(run)
        menu.addItem(actionItem("Settings…", #selector(settingsRequested), key: ","))
        menu.addItem(.separator())
        menu.addItem(actionItem("Quit Sereno", #selector(quitRequested), key: "q"))
        return menu
    }

    private func makeFlowsMenu() -> NSMenu {
        let menu = NSMenu(title: "Run Flow")
        menu.autoenablesItems = false
        guard !flows.isEmpty else {
            let empty = NSMenuItem(title: "No enabled Flows", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return menu
        }
        for flow in flows {
            let item = actionItem(flow.name, #selector(runFlowRequested(_:)))
            item.representedObject = flow.id
            menu.addItem(item)
        }
        return menu
    }

    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        return item
    }

    // MARK: Actions

    @objc private func openRequested() {
        Self.logger.notice("menu: open")
        delegate?.bridgeOpenRequested()
    }

    @objc private func settingsRequested() {
        Self.logger.notice("menu: settings")
        delegate?.bridgeSettingsRequested()
    }

    @objc private func runFlowRequested(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        Self.logger.notice("menu: run flow \(id, privacy: .public)")
        delegate?.bridgeRunFlowRequested(id)
    }

    @objc private func quitRequested() {
        Self.logger.notice("menu: quit")
        delegate?.bridgeQuitRequested()
    }
}
