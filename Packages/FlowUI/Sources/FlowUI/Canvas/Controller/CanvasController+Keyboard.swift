// CanvasController+Keyboard — the canvas part of the DESIGN §7 keyboard map. ⌘C/⌘X/⌘V/⌘A route through the
// standard edit actions (`copy(_:)` …) so the Edit menu and the canvas agree; ⌘Z/⌘K/⌘R/⌘J/⌘1/⌘2 belong to the
// shell (task 6.1) and the menu bar (6.13).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// A canvas key command's identity (the `UIKeyCommand.propertyList`).
    enum CanvasKey: String, CaseIterable {
        case duplicate, toggleEnabled, rename, delete, deleteGap, focusInspector, escape
        case next, previous, upstream, downstream
        case nudgeLeft, nudgeRight, nudgeUp, nudgeDown, nudgeLeftLarge, nudgeRightLarge, nudgeUpLarge, nudgeDownLarge
        case fit, actualSize, actualSizeAlt, zoomIn, zoomInAlt, zoomOut, testAction
    }

    extension CanvasController {
        var keyCommands: [UIKeyCommand] {
            if inlineEditor != nil {
                return []
            }
            return cachedKeyCommands
        }

        static func makeKeyCommands() -> [UIKeyCommand] {
            func command(
                _ key: CanvasKey,
                _ title: String,
                _ input: String,
                _ flags: UIKeyModifierFlags = []
            ) -> UIKeyCommand {
                let command = UIKeyCommand(
                    title: title,
                    action: #selector(CanvasContainerView.performCanvasCommand(_:)),
                    input: input,
                    modifierFlags: flags,
                    propertyList: key.rawValue
                )
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
            return [
                command(.duplicate, "Duplicate", "d", .command),
                command(.toggleEnabled, "Enable/Disable", "e", .command),
                command(.rename, "Rename", "l", .command),
                command(.delete, "Delete", "\u{8}"),
                command(.deleteGap, "Delete Leaving Gap", "\u{8}", .shift),
                command(.delete, "Delete", UIKeyCommand.inputDelete),
                command(.deleteGap, "Delete Leaving Gap", UIKeyCommand.inputDelete, .shift),
                command(.focusInspector, "Focus Inspector", "\r"),
                command(.escape, "Deselect", UIKeyCommand.inputEscape),
                command(.next, "Next Action", "\t"),
                command(.previous, "Previous Action", "\t", .shift),
                command(.upstream, "Jump Upstream", UIKeyCommand.inputUpArrow, .command),
                command(.downstream, "Jump Downstream", UIKeyCommand.inputDownArrow, .command),
                command(.nudgeLeft, "Nudge Left", UIKeyCommand.inputLeftArrow),
                command(.nudgeRight, "Nudge Right", UIKeyCommand.inputRightArrow),
                command(.nudgeUp, "Nudge Up", UIKeyCommand.inputUpArrow),
                command(.nudgeDown, "Nudge Down", UIKeyCommand.inputDownArrow),
                command(.nudgeLeftLarge, "Nudge Left 10", UIKeyCommand.inputLeftArrow, .shift),
                command(.nudgeRightLarge, "Nudge Right 10", UIKeyCommand.inputRightArrow, .shift),
                command(.nudgeUpLarge, "Nudge Up 10", UIKeyCommand.inputUpArrow, .shift),
                command(.nudgeDownLarge, "Nudge Down 10", UIKeyCommand.inputDownArrow, .shift),
                command(.fit, "Fit to Screen", "0", .command),
                command(.actualSize, "Actual Size", "0", [.command, .shift]),
                command(.actualSizeAlt, "Actual Size", ")", .command),
                command(.zoomIn, "Zoom In", "=", .command),
                command(.zoomInAlt, "Zoom In", "+", .command),
                command(.zoomOut, "Zoom Out", "-", .command),
                command(.testAction, "Test Selected Action", "r", [.command, .shift]),
            ]
        }

        func performKeyCommand(_ command: UIKeyCommand) {
            guard let raw = command.propertyList as? String, let key = CanvasKey(rawValue: raw) else { return }
            perform(key)
        }

        // swiftlint:disable:next cyclomatic_complexity
        func perform(_ key: CanvasKey) {
            switch key {
            case .duplicate: if !selection.isEmpty {
                    host.duplicateActions(selection)
                }
            case .toggleEnabled: toggleEnabled()
            case .rename: if let slug = primarySelection {
                    beginRename(slug)
                }
            case .delete: if !selection.isEmpty {
                    host.deleteActions(selection, reconnecting: true)
                }
            case .deleteGap: if !selection.isEmpty {
                    host.deleteActions(selection, reconnecting: false)
                }
            case .focusInspector: if !selection.isEmpty {
                    host.focusInspector()
                }
            case .escape: cancelInteraction()
            case .next: walk(forward: true)
            case .previous: walk(forward: false)
            case .upstream: jump(upstream: true)
            case .downstream: jump(upstream: false)
            case .nudgeLeft: nudge(dx: -1, dy: 0, large: false)
            case .nudgeRight: nudge(dx: 1, dy: 0, large: false)
            case .nudgeUp: nudge(dx: 0, dy: -1, large: false)
            case .nudgeDown: nudge(dx: 0, dy: 1, large: false)
            case .nudgeLeftLarge: nudge(dx: -1, dy: 0, large: true)
            case .nudgeRightLarge: nudge(dx: 1, dy: 0, large: true)
            case .nudgeUpLarge: nudge(dx: 0, dy: -1, large: true)
            case .nudgeDownLarge: nudge(dx: 0, dy: 1, large: true)
            case .fit: fitToScreen(animated: true)
            case .actualSize, .actualSizeAlt: zoom(to: 1, animated: true)
            case .zoomIn, .zoomInAlt: zoomIn()
            case .zoomOut: zoomOut()
            case .testAction: if let slug = primarySelection {
                    host.testAction(slug)
                }
            }
        }

        /// The first selected node in graph order (the node ⌘L, ⌘⇧R and ⌘↑/⌘↓ act on).
        var primarySelection: Slug? {
            guard !selection.isEmpty else { return nil }
            return flow.graph.topologicalOrder().first { selection.contains($0) }
        }

        /// ⌘E: disable when every selected node is enabled, else enable (the mockup's `toggleEnabled`).
        func toggleEnabled() {
            guard !selection.isEmpty else { return }
            let allEnabled = flow.actions.filter { selection.contains($0.slug) }.allSatisfy(\.enabled)
            host.setEnabled(!allEnabled, for: selection)
        }

        /// ⎋: cancel a drag or edit, else deselect (DESIGN §7).
        func cancelInteraction() {
            if inlineEditor != nil {
                cancelInlineEditor()
            } else if !selection.isEmpty {
                select([])
            }
        }

        /// ⇥ / ⇧⇥ in `FlowGraph.topologicalOrder()`; the new node is centred and focused (DESIGN §7, §11).
        func walk(forward: Bool) {
            guard let next = CanvasNavigation.step(
                from: selection, in: flow.graph.topologicalOrder(), forward: forward
            ) else { return }
            focus(next)
        }

        /// ⌘↑ / ⌘↓ (DESIGN §7).
        func jump(upstream: Bool) {
            guard let target = CanvasNavigation.jump(from: selection, in: flow, upstream: upstream) else { return }
            focus(target)
        }

        /// Keyboard selection: select, centre, move VoiceOver focus there (DESIGN §11).
        func focus(_ slug: Slug) {
            select([slug])
            center(on: slug, animated: true)
            if UIAccessibility.isVoiceOverRunning, let canvasView = renderer.view as? LayerTreeCanvasView {
                canvasView.invalidateAccessibilityElements()
                UIAccessibility.post(notification: .layoutChanged, argument: canvasView.element(for: slug))
            }
        }

        /// ↑↓←→ nudge 1 pt, ⇧ 10 pt; one undo entry per key press (DESIGN §5).
        func nudge(dx: Int, dy: Int, large: Bool) {
            guard !selection.isEmpty else { return }
            let delta = CanvasNavigation.nudge(dx: dx, dy: dy, large: large)
            var positions: [Slug: CGPoint] = [:]
            for slug in selection {
                if let frame = renderer.nodeFrame(slug) {
                    positions[slug] = CGPoint(x: frame.minX + delta.dx, y: frame.minY + delta.dy)
                }
            }
            renderer.moveNodes(positions)
            host.moveActions(positions.mapValues { Point(x: $0.x, y: $0.y) }, coalescing: false)
        }
    }

    // MARK: - Standard edit actions (Edit menu ⌘C / ⌘X / ⌘V / ⌘A)

    public extension CanvasContainerView {
        override func copy(_: Any?) {
            controller?.host.copySelection(cut: false)
        }

        override func cut(_: Any?) {
            controller?.host.copySelection(cut: true)
        }

        override func paste(_: Any?) {
            guard let controller else { return }
            controller.host.paste(at: controller.pastePoint)
        }

        override func selectAll(_: Any?) {
            guard let controller else { return }
            controller.select(Set(controller.flow.actions.map(\.slug)))
        }

        override func delete(_: Any?) {
            controller?.perform(.delete)
        }
    }
#endif
