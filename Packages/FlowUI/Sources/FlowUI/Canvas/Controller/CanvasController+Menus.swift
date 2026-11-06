// CanvasController+Menus — DESIGN §6 context menus (node, edge, canvas, output/input port) via
// `UIContextMenuInteraction`, the run badge and shortened-subtitle tooltips (DESIGN §9, D-93), and VoiceOver
// custom actions (DESIGN §11).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    extension CanvasController: UIContextMenuInteractionDelegate, UIToolTipInteractionDelegate {
        // MARK: Context menus

        public func contextMenuInteraction(
            _: UIContextMenuInteraction,
            configurationForMenuAtLocation location: CGPoint
        ) -> UIContextMenuConfiguration? {
            commitInlineEditor()
            containerView.becomeFirstResponder()
            menuPoint = location
            guard let sections = menuSections(at: location) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                self?.makeMenu(sections)
            }
        }

        /// The DESIGN §6 menu for what is under `location`; right-clicking an unselected node selects it.
        func menuSections(at location: CGPoint) -> CanvasMenuSections? {
            switch renderer.hitTest(location) {
            case let .node(slug):
                guard let action = flow.action(slug) else { return nil }
                if !selection.contains(slug) {
                    select([slug])
                }
                return CanvasMenuModel.node(action, isReturn: flow.returnAction == slug)
            case let .edge(edge):
                selectEdge(edge)
                return CanvasMenuModel.edge(edge)
            case let .outputPort(slug, port):
                return CanvasMenuModel.outputPort(CanvasPortRef(slug: slug, port: port), in: flow)
            case let .inputPort(slug):
                return CanvasMenuModel.inputPort(slug, in: flow)
            case .none:
                return CanvasMenuModel.canvas(options: options, canAutoLayout: autoLayoutHandler != nil)
            }
        }

        func makeMenu(_ sections: CanvasMenuSections) -> UIMenu {
            UIMenu(children: sections.map { section in
                UIMenu(options: .displayInline, children: section.map(makeElement))
            })
        }

        /// Items with a shortcut become `UIKeyCommand`s so the menu shows the hint (DESIGN §6); they dispatch
        /// through the container's `performMenuCommand(_:)` with the command's index as property list.
        private func makeElement(_ item: CanvasMenuItem) -> UIMenuElement {
            if !item.children.isEmpty {
                return UIMenu(title: item.title, children: item.children.map(makeElement))
            }
            var attributes: UIMenuElement.Attributes = []
            if item.isDestructive {
                attributes.insert(.destructive)
            }
            if !item.isEnabled || item.command == nil {
                attributes.insert(.disabled)
            }
            if let shortcut = item.shortcut, let command = item.command {
                let key = UIKeyCommand(
                    title: item.title,
                    action: #selector(CanvasContainerView.performMenuCommand(_:)),
                    input: shortcut.input,
                    modifierFlags: Self.flags(shortcut.modifiers),
                    propertyList: register(command)
                )
                key.attributes = attributes
                key.state = item.isChecked ? .on : .off
                return key
            }
            let handler: UIActionHandler = { [weak self] _ in
                if let command = item.command {
                    self?.run(command)
                }
            }
            return UIAction(
                title: item.title, attributes: attributes, state: item.isChecked ? .on : .off, handler: handler
            )
        }

        private static func flags(_ modifiers: CanvasShortcut.Modifiers) -> UIKeyModifierFlags {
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
            return flags
        }

        /// Menu commands with shortcut hints are kept here while the menu is up (property lists must be plist
        /// values, so the command travels as an index).
        private func register(_ command: CanvasMenuCommand) -> Int {
            menuCommands.append(command)
            return menuCommands.count - 1
        }

        func performMenuCommand(_ sender: UICommand) {
            guard let index = sender.propertyList as? Int, menuCommands.indices.contains(index) else { return }
            run(menuCommands[index])
        }

        public func contextMenuInteraction(
            _: UIContextMenuInteraction,
            willEndFor _: UIContextMenuConfiguration,
            animator: (any UIContextMenuInteractionAnimating)?
        ) {
            animator?.addCompletion { [weak self] in
                self?.menuCommands.removeAll()
            }
        }

        // swiftlint:disable:next cyclomatic_complexity
        func run(_ command: CanvasMenuCommand) {
            let at = canvasPoint(menuPoint)
            switch command {
            case let .runFromHere(slug): host.runFlow(from: slug)
            case let .testAction(slug): host.testAction(slug)
            case let .rename(slug): beginRename(slug)
            case .duplicate: host.duplicateActions(selection)
            case let .toggleEnabled(enable): host.setEnabled(enable, for: selection)
            case .copy, .copyAsJSON: host.copySelection(cut: false)
            case let .setReturn(slug): host.setReturnAction(slug)
            case let .addNote(slug): beginNoteEditing(slug)
            case let .openDevice(slug): host.openDevice(for: slug)
            case .delete: host.deleteActions(selection, reconnecting: true)
            case let .insertAction(edge): host.presentInsertPalette(on: edge)
            case let .deleteEdge(edge): host.deleteEdge(edge)
            case .addAction: host.presentPalette(at: at, connectingFrom: nil)
            case .paste: host.paste(at: at)
            case .selectAll: select(Set(flow.actions.map(\.slug)))
            case .fitToScreen: fitToScreen(animated: true)
            case .autoLayout: autoLayoutHandler?()
            case .toggleGrid: toggleOption(\.showGrid)
            case .toggleSnap: toggleOption(\.snapToGrid)
            case .toggleMinimap: toggleOption(\.showMinimap)
            case let .connect(edge): host.connect(edge)
            case let .disconnectAllInputs(slug): host.disconnectAllInputs(of: slug)
            }
        }

        // MARK: Tooltip

        /// Hovering a run badge shows `code: message` (DESIGN §9); hovering the rest of a node whose subtitle
        /// is shortened shows the whole line (D-93). The system tooltip only appears while the pointer rests
        /// with no button down, so it never takes part in a drag, a click, the context menu or a connection.
        public func toolTipInteraction(
            _: UIToolTipInteraction,
            configurationAt point: CGPoint
        ) -> UIToolTipConfiguration? {
            guard nodeDrag == nil, connectionDrag == nil, marquee == nil,
                  case let .node(slug) = renderer.hitTest(point),
                  let frame = renderer.nodeFrame(slug)
            else { return nil }
            let size = NodeMetrics.badgeSize + 2 * NodeMetrics.pulseSpread
            let badgeLeft = frame.minX + NodeMetrics.badgeLeft - NodeMetrics.pulseSpread
            let badge = CGRect(
                x: badgeLeft,
                y: frame.minY + NodeMetrics.badgeTop - NodeMetrics.pulseSpread,
                width: size,
                height: size
            ).applying(renderer.viewport.transform)
            if badge.contains(point) {
                guard let runOverlay, let tooltip = CanvasRunStyle.node(slug, in: runOverlay).tooltip else {
                    return nil
                }
                return UIToolTipConfiguration(toolTip: tooltip, in: badge)
            }
            // The card left of the badge column, so moving onto the badge asks again.
            let card = CGRect(x: frame.minX, y: frame.minY, width: badgeLeft - frame.minX, height: frame.height)
                .applying(renderer.viewport.transform)
            guard card.contains(point), let line = renderer.currentNode(slug)?.subtitleLine.toolTip else { return nil }
            return UIToolTipConfiguration(toolTip: line, in: card)
        }

        // MARK: Accessibility

        /// Node elements get the node menu as custom actions (DESIGN §11).
        func decorateAccessibility(_ element: CanvasAccessibilityElement) {
            guard element.port == nil, let action = flow.action(element.slug) else { return }
            let slug = element.slug
            let items = CanvasMenuModel.node(action, isReturn: flow.returnAction == slug).flatMap(\.self)
            element.accessibilityCustomActions = items.compactMap { item in
                guard let command = item.command, item.isEnabled else { return nil }
                return UIAccessibilityCustomAction(name: item.title) { [weak self] _ in
                    guard let self else { return false }
                    if !selection.contains(slug) {
                        select([slug])
                    }
                    run(command)
                    return true
                }
            }
        }
    }
#endif
