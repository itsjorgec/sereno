// NodeLayer — one Core Animation layer per canvas node, drawing DESIGN §3's node anatomy with sublayers
// (ADR 0015 option A), plus its states, run styling and level-of-detail.

#if canImport(UIKit)
    import CoreText
    import FlowEngine
    import UIKit

    /// Everything about a node's look that is not its content (DESIGN §3 states, §9 run styling).
    struct NodeVisualState: Equatable {
        var hovered = false
        var selected = false
        var dragging = false
        var dropTarget = false
        var onPath = false
        var dimmed = false
        /// The `error` port shows on hover and selection when it is not connected (DESIGN §3).
        var errorPortRevealed = false
        var durationText: String?
        var pulses = false
    }

    /// A node card (DESIGN §3): the layer itself is the rounded `surfaceRaised` card with the hairline `border`
    /// and `shadow.node`; sublayers draw the 4 pt category stripe, the 26×26 icon tile, name (13 semibold,
    /// middle truncation), subtitle (11 secondary, tail truncation), last-run badge, optional footer, and the
    /// ports. State layers (ring, halo, dashed border, pulse, duration) are created only when first needed.
    ///
    /// Frames are in the node's own coordinates; moving a node sets this layer's frame and nothing else.
    /// Below the level-of-detail zoom every text sublayer is hidden (ADR 0015).
    final class NodeLayer: CALayer {
        /// Index of the node in the renderer's arrays (`CanvasScene.nodes` order); kept current by the renderer.
        var nodeIndex = -1
        private(set) var node: CanvasNode?
        var state = NodeVisualState()
        /// Text is attached lazily, the first time the node is shown above the level-of-detail zoom, so a
        /// Flow opened zoomed out never rasterises any text (ADR 0015).
        private(set) var isDetailed = false
        private var textAttached = false
        /// `shadow.node` / `shadow.drag` opacity for the current state; dropped below the level-of-detail
        /// zoom, where a 1–3 pt shadow is invisible but still costs the compositor a pass per node.
        var styledShadowOpacity: Float = 0

        let stripe = CAShapeLayer()
        let icon = CALayer()
        let nameText = CATextLayer()
        let subtitleText = CATextLayer()
        let badge = CALayer()
        var footerText: CATextLayer?
        var footerDivider: CALayer?
        var durationLabel: CATextLayer?
        var pulse: CALayer?
        private(set) var ports: [PortLayer] = []
        var ghostErrorPort: PortLayer?
        var ring: CALayer?
        var halo: CALayer?
        var dashedBorder: CAShapeLayer?
        private var connected: Set<CanvasPortKey> = []

        /// The backing scale last applied to the text sublayers (applied lazily while text is hidden).
        private(set) var textScale: CGFloat = 0
        private var wantedTextScale: CGFloat = 0

        @MainActor
        init(node: CanvasNode, connected: Set<CanvasPortKey>, style: LayerTreeStyle, options: LayerTreeOptions) {
            super.init()
            self.node = node
            self.connected = connected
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
            buildPorts(node: node)
            for layer in [stripe, icon, badge] {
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

        var slug: Slug? {
            node?.slug
        }

        /// Every text sublayer (name, subtitle, footer, port labels, duration).
        private var textLayers: [CATextLayer] {
            var layers = [nameText, subtitleText]
            if let footerText {
                layers.append(footerText)
            }
            if let durationLabel {
                layers.append(durationLabel)
            }
            for port in ports + [ghostErrorPort].compactMap(\.self) {
                if let label = port.label {
                    layers.append(label)
                }
            }
            return layers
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
            subtitleText.frame = subtitleFrame(withDuration: false)
            configure(subtitleText, text: node.subtitle, font: NodeFonts.subtitle, truncation: .end)

            let size = NodeMetrics.badgeSize
            badge.frame = CGRect(
                x: NodeMetrics.badgeLeft, y: nameText.frame.midY - size / 2, width: size, height: size
            )
            badge.cornerRadius = size / 2
            badge.borderWidth = NodeMetrics.badgeRing
        }

        func subtitleFrame(withDuration: Bool) -> CGRect {
            CGRect(
                x: NodeMetrics.titleLeft,
                y: nameText.frame.maxY + NodeMetrics.subtitleGap,
                width: CanvasGeometry.subtitleWidth(withDuration: withDuration),
                height: NodeMetrics.subtitleLineHeight
            )
        }

        @MainActor
        private func buildFooter(_ footer: String) {
            let top = CanvasGeometry.nodeMinHeight
            let divider = CALayer()
            divider.frame = CGRect(
                x: CanvasGeometry.nodeStripeWidth, y: top, width: bounds.width - CanvasGeometry.nodeStripeWidth,
                height: 1
            )
            let text = CATextLayer()
            text.frame = CGRect(
                x: NodeMetrics.contentLeft,
                y: top + NodeMetrics.footerTop - 3,
                width: bounds.width - NodeMetrics.contentLeft - NodeMetrics.paddingX,
                height: NodeMetrics.subtitleLineHeight
            )
            configure(text, text: footer, font: NodeFonts.subtitle, truncation: .end)
            addSublayer(divider)
            footerDivider = divider
            footerText = text
        }

        /// Input on top; outputs along the bottom, labelled when there is more than one (Condition's
        /// `true`/`false`) and always for `error` (DESIGN §3).
        @MainActor
        private func buildPorts(node: CanvasNode) {
            let origin = node.frame.origin
            func local(_ point: CGPoint) -> CGPoint {
                CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            }
            if let input = node.inputPort {
                ports.append(PortLayer(port: nil, center: local(input), label: nil))
            }
            let labelled = node.outputPorts.count(where: { $0.key != .error }) > 1
            let ordered = node.outputPorts.sorted { $0.value.x < $1.value.x }
            for (port, center) in ordered {
                let label = labelled || port == .error ? port.rawValue : nil
                ports.append(PortLayer(port: port, center: local(center), label: label))
            }
            for port in ports {
                port.isConnected = connected.contains(port.key)
                addSublayer(port)
            }
        }

        @MainActor
        func configure(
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

        // MARK: Content

        /// In-place update of text, badge and enabled state (`CanvasSceneDiff.updatedNodes`); structural
        /// changes (type, height, ports) rebuild the layer instead.
        @MainActor
        func update(node new: CanvasNode, style: LayerTreeStyle) {
            let old = node
            node = new
            if old?.name != new.name {
                nameText.string = new.name
            }
            if old?.subtitleLine != new.subtitleLine {
                applySubtitle(style: style)
            }
            if old?.footer != new.footer, let footer = new.footer {
                footerText?.string = footer
            }
            footerText?.foregroundColor = style.footer(new)
            if old?.badge != new.badge {
                let colors = style.badge(new.badge)
                badge.backgroundColor = colors.fill
                badge.borderColor = colors.ring
                badge.borderWidth = new.badge == .waiting ? NodeMetrics.waitingRing : NodeMetrics.badgeRing
            }
            if old?.enabled != new.enabled {
                applyEnabled(style: style)
            }
        }

        /// The subtitle in `textSecondary`, with a leading "Choose a device" / "Missing device" in `warning`
        /// (D-93). A plain line stays a plain string; only a line with a warning becomes an attributed string,
        /// which carries its own font and colours (CATextLayer ignores `font` and `foregroundColor` then).
        @MainActor
        func applySubtitle(style: LayerTreeStyle) {
            guard let line = node?.subtitleLine else { return }
            subtitleText.foregroundColor = style.textSecondary
            let length = line.warningLength
            guard length > 0 else {
                if (subtitleText.string as? String) != line.text {
                    subtitleText.string = line.text
                }
                return
            }
            let text = NSMutableAttributedString(
                string: line.text,
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): NodeFonts.subtitle,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): style.textSecondary,
                ]
            )
            text.addAttribute(
                NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                value: style.warning,
                range: NSRange(location: 0, length: length)
            )
            subtitleText.string = text
        }

        /// Moves the card (and its ports with it) to `frame.origin`.
        func move(to origin: CGPoint) {
            frame.origin = origin
            node?.frame.origin = origin
        }

        @MainActor
        func setConnected(_ keys: Set<CanvasPortKey>, style: LayerTreeStyle) {
            guard keys != connected else { return }
            connected = keys
            for port in ports {
                port.isConnected = keys.contains(port.key)
                port.apply(style: style)
            }
        }

        // MARK: Style

        /// Applies every colour for the current appearance (DESIGN §2.4, §3).
        @MainActor
        func apply(style: LayerTreeStyle) {
            guard let node else { return }
            backgroundColor = style.surfaceRaised
            shadowColor = UIColor.black.cgColor
            stripe.fillColor = style.category(node.category)
            icon.contents = NodeIconTiles.tile(for: node.type, style: style)
            nameText.foregroundColor = style.textPrimary
            applySubtitle(style: style)
            footerText?.foregroundColor = style.footer(node)
            footerDivider?.backgroundColor = style.border
            durationLabel?.foregroundColor = style.textSecondary
            let badgeColors = style.badge(node.badge)
            badge.backgroundColor = badgeColors.fill
            badge.borderColor = badgeColors.ring
            badge.borderWidth = node.badge == .waiting ? NodeMetrics.waitingRing : NodeMetrics.badgeRing
            pulse?.backgroundColor = style.accentSoft
            for port in ports + [ghostErrorPort].compactMap(\.self) {
                port.apply(style: style)
            }
            dashedBorder?.strokeColor = style.borderStrong
            applyEnabled(style: style)
            applyState(style: style)
        }

        /// Disabled = 50% opacity + dashed border (DESIGN §3); dimmed multiplies 35% on top (D-23).
        @MainActor
        func applyEnabled(style: LayerTreeStyle) {
            let enabled = node?.enabled ?? true
            opacity = (enabled ? 1 : 0.5) * (state.dimmed ? CanvasRunStyle.dimmedOpacity : 1)
            guard !enabled else {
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

        // MARK: Level of detail and text scale

        /// Below the level-of-detail zoom every text sublayer is hidden (ADR 0015); stripe, card, icon, badge
        /// and port rings stay.
        func setDetailed(_ detailed: Bool) {
            guard detailed != isDetailed else { return }
            isDetailed = detailed
            if detailed {
                attachText()
                if wantedTextScale > 0, wantedTextScale != textScale {
                    applyTextScale(wantedTextScale)
                }
            }
            for layer in textLayers {
                layer.isHidden = !detailed
                if detailed {
                    if layer.contents == nil {
                        layer.setNeedsDisplay()
                    }
                } else {
                    // Free the bitmap; it is redrawn when the node shows text again.
                    layer.contents = nil
                }
            }
            durationLabel?.isHidden = !detailed || state.durationText == nil
            shadowOpacity = detailed ? styledShadowOpacity : 0
        }

        private func attachText() {
            if !textAttached {
                textAttached = true
                addSublayer(nameText)
                addSublayer(subtitleText)
                if let footerText {
                    addSublayer(footerText)
                }
            }
            for port in ports + [ghostErrorPort].compactMap(\.self) {
                port.attachLabel()
            }
        }

        /// Sets the backing scale of every text sublayer (screen scale × zoom, once a zoom settles). While the
        /// text is hidden the scale is remembered and applied when it shows again.
        func setTextScale(_ scale: CGFloat) {
            wantedTextScale = scale
            guard isDetailed else { return }
            applyTextScale(scale)
        }

        private func applyTextScale(_ scale: CGFloat) {
            textScale = scale
            for layer in textLayers where layer.contentsScale != scale {
                layer.contentsScale = scale
            }
        }

        /// The scale the text wants (used to order the rescale pass).
        var pendingTextScale: CGFloat {
            isDetailed ? textScale : wantedTextScale
        }

        /// Number of layers this node contributes, itself included.
        var layerCount: Int {
            1 + (sublayers ?? []).reduce(0) { $0 + 1 + ($1.sublayers?.count ?? 0) }
        }
    }

    /// How a port is emphasised (DESIGN §3, §5).
    enum PortEmphasis {
        case none
        /// A valid target during a connection drag: accent ring, `accentSoft` fill.
        case candidate
        /// Hovered, the drag source, or the nearest valid target: accent ring and 1.3×.
        case active
    }

    /// A port ring (DESIGN §3): 10 pt, 2 pt `borderStrong` ring on `surfaceRaised`, filled `borderStrong`
    /// when connected; the `error` port rings in `danger`.
    final class PortLayer: CALayer {
        /// `nil` for the input port.
        private(set) var port: FlowEngine.Port?
        private(set) var label: CATextLayer?
        var isConnected = false
        private var emphasis = PortEmphasis.none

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

        /// Port labels are attached with the node's text (level-of-detail, ADR 0015).
        func attachLabel() {
            if let label, label.superlayer == nil {
                addSublayer(label)
            }
        }

        var key: CanvasPortKey {
            port.map(CanvasPortKey.output) ?? .input
        }

        @MainActor
        func apply(style: LayerTreeStyle) {
            let ring = port == .error ? style.danger : style.borderStrong
            switch emphasis {
            case .none:
                borderColor = ring
                backgroundColor = isConnected ? ring : style.surfaceRaised
            case .candidate, .active:
                borderColor = port == .error ? style.danger : style.accent
                backgroundColor = isConnected ? style.accent : style.accentSoft
            }
            label?.foregroundColor = port == .error ? style.danger : style.textSecondary
        }

        @MainActor
        func setEmphasis(_ new: PortEmphasis, style: LayerTreeStyle) {
            guard new != emphasis else { return }
            emphasis = new
            let scale = new == .active ? CanvasInteractionMetrics.portHoverScale : 1
            setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            apply(style: style)
        }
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
