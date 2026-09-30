// NodeLayer — one Core Animation layer per canvas node, drawing DESIGN §3's node anatomy with sublayers
// (ADR 0015 option A, task 2.5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// A node card (DESIGN §3): the layer itself is the rounded `surfaceRaised` card with the hairline `border`
    /// and `shadow.node`; sublayers draw the 4 pt category stripe, the 26×26 icon tile, name (13 semibold,
    /// middle truncation), subtitle (11 secondary, tail truncation), last-run badge, optional footer, and the
    /// ports. Selection (2 pt `accent` ring) and the disabled dashed border are created only when needed.
    ///
    /// Frames are in the node's own coordinates; moving a node sets this layer's `position` and nothing else.
    final class NodeLayer: CALayer {
        /// Index of the node in the renderer's arrays (`CanvasScene.nodes` order).
        private(set) var nodeIndex = -1
        private(set) var category: ActionCategory = .trigger
        private(set) var badgeState: CanvasBadge = .never
        private(set) var isEnabled = true
        private(set) var isSelected = false

        private let stripe = CAShapeLayer()
        private let icon = CALayer()
        private let nameText = CATextLayer()
        private let subtitleText = CATextLayer()
        private let badge = CALayer()
        private var footerText: CATextLayer?
        private var footerDivider: CALayer?
        private(set) var ports: [PortLayer] = []
        private var selectionRing: CALayer?
        private var dashedBorder: CAShapeLayer?
        private var actionType: ActionType = .deviceEvent

        /// The backing scale last applied to the text sublayers.
        private(set) var textScale: CGFloat = 0
        /// Every text sublayer, for `contentsScale` updates on zoom end.
        private(set) var textLayers: [CATextLayer] = []

        @MainActor
        init(node: CanvasNode, index: Int, connected: Set<PortKey>, style: LayerTreeStyle, options: LayerTreeOptions) {
            super.init()
            nodeIndex = index
            category = node.category
            badgeState = node.badge
            isEnabled = node.enabled
            actionType = node.type
            frame = node.frame
            cornerRadius = CanvasGeometry.nodeCornerRadius
            borderWidth = 1
            if options.shadows {
                shadowOffset = CGSize(width: 0, height: 1.5)
                shadowRadius = 3
                shadowPath = CGPath(
                    roundedRect: bounds,
                    cornerWidth: CanvasGeometry.nodeCornerRadius,
                    cornerHeight: CanvasGeometry.nodeCornerRadius,
                    transform: nil
                )
            }
            buildHeader(node: node)
            if let footer = node.footer {
                buildFooter(footer)
            }
            buildPorts(node: node, connected: connected)
            for layer in [stripe, icon, nameText, subtitleText, badge] {
                addSublayer(layer)
            }
            apply(style: style)
        }

        override init(layer: Any) {
            super.init(layer: layer)
            if let other = layer as? NodeLayer {
                nodeIndex = other.nodeIndex
            }
        }

        required init?(coder _: NSCoder) {
            nil
        }

        // MARK: Build

        @MainActor
        private func buildHeader(node: CanvasNode) {
            let height = CanvasGeometry.nodeMinHeight
            stripe.path = NodeStripePath.path(height: bounds.height)
            let tile = CanvasGeometry.iconTileSize
            icon.frame = CGRect(x: NodeMetrics.contentLeft, y: (height - tile) / 2, width: tile, height: tile)
            icon.contentsScale = NodeIconTiles.renderScale

            let titleTop = (height - NodeMetrics.nameLineHeight - NodeMetrics.subtitleGap
                - NodeMetrics.subtitleLineHeight) / 2
            let nameWidth = NodeMetrics.badgeLeft - NodeMetrics.gap - NodeMetrics.titleLeft
            nameText.frame = CGRect(
                x: NodeMetrics.titleLeft, y: titleTop, width: nameWidth, height: NodeMetrics.nameLineHeight
            )
            configure(nameText, text: node.name, font: NodeFonts.name, truncation: .middle)

            let subtitleWidth = bounds.width - NodeMetrics.paddingX - NodeMetrics.titleLeft
            subtitleText.frame = CGRect(
                x: NodeMetrics.titleLeft,
                y: nameText.frame.maxY + NodeMetrics.subtitleGap,
                width: subtitleWidth,
                height: NodeMetrics.subtitleLineHeight
            )
            configure(subtitleText, text: node.subtitle, font: NodeFonts.subtitle, truncation: .end)

            let size = NodeMetrics.badgeSize
            badge.frame = CGRect(
                x: NodeMetrics.badgeLeft, y: nameText.frame.midY - size / 2, width: size, height: size
            )
            badge.cornerRadius = size / 2
            badge.borderWidth = NodeMetrics.badgeRing
            textLayers = [nameText, subtitleText]
        }

        @MainActor
        private func buildFooter(_ footer: String) {
            let top = CanvasGeometry.nodeMinHeight
            let divider = CALayer()
            divider.frame = CGRect(x: CanvasGeometry.nodeStripeWidth, y: top, width: bounds.width, height: 1)
            let text = CATextLayer()
            text.frame = CGRect(
                x: NodeMetrics.contentLeft,
                y: top + NodeMetrics.footerTop - 3,
                width: bounds.width - NodeMetrics.contentLeft - NodeMetrics.paddingX,
                height: NodeMetrics.subtitleLineHeight
            )
            configure(text, text: footer, font: NodeFonts.subtitle, truncation: .end)
            addSublayer(divider)
            addSublayer(text)
            footerDivider = divider
            footerText = text
            textLayers.append(text)
        }

        @MainActor
        private func buildPorts(node: CanvasNode, connected: Set<PortKey>) {
            let origin = node.frame.origin
            func local(_ point: CGPoint) -> CGPoint {
                CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            }
            if let input = node.inputPort {
                ports.append(PortLayer(port: nil, center: local(input), label: nil))
            }
            let labelled = node.outputPorts.count > 1
            let ordered = node.outputPorts.sorted { $0.value.x < $1.value.x }
            for (port, center) in ordered {
                let label = labelled || port == .error ? port.rawValue : nil
                ports.append(PortLayer(port: port, center: local(center), label: label))
            }
            for port in ports {
                port.isConnected = connected.contains(port.key)
                addSublayer(port)
                if let label = port.label {
                    textLayers.append(label)
                }
            }
        }

        @MainActor
        private func configure(
            _ layer: CATextLayer,
            text: String,
            font: UIFont,
            truncation: CATextLayerTruncationMode
        ) {
            layer.string = text
            layer.font = font
            layer.fontSize = font.pointSize
            layer.truncationMode = truncation
            layer.isWrapped = false
            layer.alignmentMode = .left
        }

        // MARK: Style

        /// Applies every colour for the current appearance (DESIGN §2.4, §3).
        @MainActor
        func apply(style: LayerTreeStyle) {
            backgroundColor = style.surfaceRaised
            borderColor = style.border
            shadowColor = UIColor.black.cgColor
            shadowOpacity = shadowPath == nil ? 0 : style.shadowOpacity
            stripe.fillColor = style.category(category)
            icon.contents = NodeIconTiles.tile(for: actionType, style: style)
            nameText.foregroundColor = style.textPrimary
            subtitleText.foregroundColor = style.textSecondary
            footerText?.foregroundColor = style.textSecondary
            footerDivider?.backgroundColor = style.border
            let badgeColors = style.badge(badgeState)
            badge.backgroundColor = badgeColors.fill
            badge.borderColor = badgeColors.ring
            for port in ports {
                port.apply(style: style)
            }
            selectionRing?.borderColor = style.accent
            dashedBorder?.strokeColor = style.borderStrong
            applyEnabled(style: style)
        }

        /// Selected = 2 pt `accent` ring outside the card, no fill (DESIGN §2.4, §3).
        @MainActor
        func setSelected(_ selected: Bool, style: LayerTreeStyle) {
            guard selected != isSelected else { return }
            isSelected = selected
            if selected, selectionRing == nil {
                let ring = CALayer()
                let inset = -NodeMetrics.selectionRing
                ring.frame = bounds.insetBy(dx: inset, dy: inset)
                ring.cornerRadius = CanvasGeometry.nodeCornerRadius + NodeMetrics.selectionRing
                ring.borderWidth = NodeMetrics.selectionRing
                ring.borderColor = style.accent
                addSublayer(ring)
                selectionRing = ring
            }
            selectionRing?.isHidden = !selected
        }

        /// Disabled = 50% opacity + dashed border (DESIGN §3). `CALayer` borders cannot dash, so the dashed
        /// border is a `CAShapeLayer` created only for disabled nodes.
        @MainActor
        private func applyEnabled(style: LayerTreeStyle) {
            opacity = isEnabled ? 1 : 0.5
            guard !isEnabled else {
                dashedBorder?.isHidden = true
                borderWidth = 1
                return
            }
            if dashedBorder == nil {
                let dashed = CAShapeLayer()
                dashed.path = CGPath(
                    roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                    cornerWidth: CanvasGeometry.nodeCornerRadius,
                    cornerHeight: CanvasGeometry.nodeCornerRadius,
                    transform: nil
                )
                dashed.fillColor = nil
                dashed.lineWidth = 1
                dashed.lineDashPattern = [4, 3]
                addSublayer(dashed)
                dashedBorder = dashed
            }
            dashedBorder?.strokeColor = style.borderStrong
            dashedBorder?.isHidden = false
            borderWidth = 0
        }

        /// Sets the backing scale of every text sublayer (screen scale × zoom, set once a zoom settles).
        @MainActor
        func setTextScale(_ scale: CGFloat) {
            textScale = scale
            for layer in textLayers where layer.contentsScale != scale {
                layer.contentsScale = scale
            }
        }

        /// Number of layers this node contributes, itself included.
        var layerCount: Int {
            1 + (sublayers ?? []).reduce(0) { $0 + 1 + ($1.sublayers?.count ?? 0) }
        }
    }

    /// A port ring (DESIGN §3): 10 pt, 2 pt `borderStrong` ring on `surfaceRaised`, filled `borderStrong`
    /// when connected; the `error` port rings in `danger`. `contains(_:)` is widened to the 24 pt hit target
    /// so `CALayer.hitTest(_:)` finds ports the way the spatial-index path does.
    final class PortLayer: CALayer {
        /// `nil` for the input port.
        private(set) var port: FlowEngine.Port?
        private(set) var label: CATextLayer?
        var isConnected = false

        @MainActor
        init(port: FlowEngine.Port?, center: CGPoint, label text: String?) {
            super.init()
            self.port = port
            let size = CanvasGeometry.portSize
            frame = CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
            cornerRadius = size / 2
            borderWidth = NodeMetrics.portRing
            if let text {
                let label = CATextLayer()
                let width = NodeMetrics.portLabelWidth
                label.frame = CGRect(
                    x: size / 2 - width / 2,
                    y: size / 2 + NodeMetrics.portLabelTop,
                    width: width,
                    height: NodeMetrics.portLabelSize + 3
                )
                label.string = text
                label.font = NodeFonts.portLabel
                label.fontSize = NodeMetrics.portLabelSize
                label.alignmentMode = .center
                addSublayer(label)
                self.label = label
            }
        }

        override init(layer: Any) {
            super.init(layer: layer)
            if let other = layer as? PortLayer {
                port = other.port
            }
        }

        required init?(coder _: NSCoder) {
            nil
        }

        var isInput: Bool {
            port == nil
        }

        var key: PortKey {
            port.map(PortKey.output) ?? .input
        }

        @MainActor
        func apply(style: LayerTreeStyle) {
            let ring = port == .error ? style.danger : style.borderStrong
            borderColor = ring
            backgroundColor = isConnected ? ring : style.surfaceRaised
            label?.foregroundColor = port == .error ? style.danger : style.textSecondary
        }

        override func contains(_ point: CGPoint) -> Bool {
            let half = CanvasGeometry.portHitSize / 2
            return abs(point.x - bounds.midX) <= half && abs(point.y - bounds.midY) <= half
        }
    }

    /// A port of one node: its input, or one of its outputs.
    enum PortKey: Hashable {
        case input
        case output(FlowEngine.Port)
    }

    /// The category stripe: the left 4 pt of the rounded card, so it follows the card's corners without
    /// masking (masking would force an offscreen pass per node).
    @MainActor
    enum NodeStripePath {
        private static var cache: [CGFloat: CGPath] = [:]

        static func path(height: CGFloat) -> CGPath {
            if let cached = cache[height] {
                return cached
            }
            let card = CGPath(
                roundedRect: CGRect(x: 0, y: 0, width: CanvasGeometry.nodeWidth, height: height),
                cornerWidth: CanvasGeometry.nodeCornerRadius,
                cornerHeight: CanvasGeometry.nodeCornerRadius,
                transform: nil
            )
            let slice = CGPath(
                rect: CGRect(x: 0, y: 0, width: CanvasGeometry.nodeStripeWidth, height: height),
                transform: nil
            )
            let path = card.intersection(slice)
            cache[height] = path
            return path
        }
    }
#endif
