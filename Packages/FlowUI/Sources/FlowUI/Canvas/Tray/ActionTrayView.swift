// ActionTrayView — the 44 pt left rail of the 11 action types grouped by category (DESIGN §5 "Add", §12
// #11; the mockup's `buildTray`): click adds at the viewport centre (D-10 cascade is the host's), drag drops
// on the canvas at the cursor. Hovering reports to the host, which shows the D-52 hover card.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    @MainActor
    final class ActionTrayView: UIView, UIDragInteractionDelegate {
        static let width: CGFloat = 44
        static let itemSize: CGFloat = 30

        typealias HoverEvent = TrayHoverSchedule.Event

        /// A click on an item.
        var onAdd: ((ActionType) -> Void)?
        /// Pointer enter/move/exit over the tiles, clicks and drag starts, for the hover card (D-52). Tile
        /// frames are in the superview's coordinates.
        var onHover: ((HoverEvent) -> Void)?

        private var buttons: [ActionType: UIButton] = [:]
        /// The tile under the pointer, drawn with the category hairline.
        private var highlighted: ActionType?
        /// The tile last reported through `onHover`; kept while the pointer crosses the gaps between tiles.
        private var reported: ActionType?
        private var separators: [UIView] = []
        private let border = UIView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            setUp()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            setUp()
        }

        /// Types grouped by category in `ActionCategory` order, each group in `ActionType.allCases` order.
        static var groups: [[ActionType]] {
            ActionCategory.allCases.map { category in ActionType.allCases.filter { $0.category == category } }
                .filter { !$0.isEmpty }
        }

        private func setUp() {
            backgroundColor = CanvasPalette.surface
            accessibilityLabel = "Action tray"
            border.backgroundColor = CanvasPalette.border
            addSubview(border)
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hoverChanged(_:))))
            for (index, group) in Self.groups.enumerated() {
                for type in group {
                    let button = makeButton(type)
                    buttons[type] = button
                    addSubview(button)
                }
                if index < Self.groups.count - 1 {
                    let separator = UIView()
                    separator.backgroundColor = CanvasPalette.border
                    separator.isAccessibilityElement = false
                    separators.append(separator)
                    addSubview(separator)
                }
            }
        }

        /// A 30 pt tile: the category glyph on a 14% category fill, a category hairline on hover (mockup
        /// `.tray-item`). A custom button so the Mac idiom's push-button chrome never applies (DESIGN §2.5).
        private func makeButton(_ type: ActionType) -> UIButton {
            let tint = CanvasPalette.category(type.category)
            let button = UIButton(type: .custom)
            let glyph = UIImage(
                systemName: ActionSymbols.name(for: type),
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            )?.withTintColor(tint, renderingMode: .alwaysOriginal)
            button.setImage(glyph, for: .normal)
            button.backgroundColor = tint.withAlphaComponent(0.14)
            button.layer.cornerRadius = DesignTokens.Radius.control
            button.layer.borderWidth = 1
            button.layer.borderColor = UIColor.clear.cgColor
            button.accessibilityLabel = "Add \(type.label)"
            button.addAction(UIAction { [weak self] _ in
                self?.onHover?(.clicked)
                self?.onAdd?(type)
            }, for: .primaryActionTriggered)
            let drag = UIDragInteraction(delegate: self)
            drag.isEnabled = true
            button.addInteraction(drag)
            button.tag = ActionType.allCases.firstIndex(of: type) ?? 0
            return button
        }

        /// One recognizer on the whole rail, so moving between tiles is a `moved`, not an exit and an enter.
        @objc private func hoverChanged(_ gesture: UIHoverGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed else {
                setHighlighted(nil)
                report(nil)
                return
            }
            let location = gesture.location(in: self)
            let tile = buttons.first { $0.value.frame.contains(location) }?.key
            setHighlighted(tile)
            if let tile {
                report(tile)
            } else if !tileBand.contains(location.y) {
                report(nil)
            }
        }

        /// The vertical span from the first tile's top to the last tile's bottom: gaps inside it keep the card.
        private var tileBand: ClosedRange<CGFloat> {
            let frames = buttons.values.map(\.frame)
            guard let top = frames.map(\.minY).min(), let bottom = frames.map(\.maxY).max() else { return 0 ... 0 }
            return top ... bottom
        }

        private func report(_ tile: ActionType?) {
            guard tile != reported else { return }
            let previous = reported
            reported = tile
            guard let tile, let button = buttons[tile] else {
                onHover?(.exited)
                return
            }
            let frame = button.convert(button.bounds, to: superview ?? self)
            onHover?(previous == nil ? .entered(tile, frame) : .moved(tile, frame))
        }

        private func setHighlighted(_ tile: ActionType?) {
            guard tile != highlighted else { return }
            if let highlighted {
                buttons[highlighted]?.layer.borderColor = UIColor.clear.cgColor
            }
            highlighted = tile
            if let tile {
                let tint = CanvasPalette.category(tile.category)
                buttons[tile]?.layer.borderColor = tint.resolvedColor(with: traitCollection).cgColor
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            border.frame = CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height)
            let size = Self.itemSize
            let x = (bounds.width - 1 - size) / 2
            var y = DesignTokens.Spacing.sp2
            let gap: CGFloat = 3
            for (index, group) in Self.groups.enumerated() {
                for type in group {
                    buttons[type]?.frame = CGRect(x: x, y: y, width: size, height: size)
                    y += size + gap
                }
                if index < separators.count {
                    y += DesignTokens.Spacing.sp1 - gap
                    separators[index].frame = CGRect(x: (bounds.width - 1 - 18) / 2, y: y, width: 18, height: 1)
                    y += 1 + DesignTokens.Spacing.sp1 + gap
                }
            }
        }

        // MARK: UIDragInteractionDelegate

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning _: any UIDragSession) -> [UIDragItem] {
            guard let button = interaction.view as? UIButton, ActionType.allCases.indices.contains(button.tag) else {
                return []
            }
            let type = ActionType.allCases[button.tag]
            onHover?(.dragStarted)
            let provider = NSItemProvider(object: type.rawValue as NSString)
            let item = UIDragItem(itemProvider: provider)
            item.localObject = CanvasTrayDragPayload(type: type)
            return [item]
        }

        func dragInteraction(
            _ interaction: UIDragInteraction,
            previewForLifting _: UIDragItem,
            session _: any UIDragSession
        ) -> UITargetedDragPreview? {
            guard let view = interaction.view else { return nil }
            let parameters = UIDragPreviewParameters()
            parameters.visiblePath = UIBezierPath(roundedRect: view.bounds, cornerRadius: DesignTokens.Radius.control)
            return UITargetedDragPreview(view: view, parameters: parameters)
        }
    }

    /// The local payload of a tray drag (the canvas accepts only these).
    final class CanvasTrayDragPayload: NSObject {
        let type: ActionType

        init(type: ActionType) {
            self.type = type
        }
    }
#endif
