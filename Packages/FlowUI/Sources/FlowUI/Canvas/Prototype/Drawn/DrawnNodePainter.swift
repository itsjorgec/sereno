// DrawnNodePainter — paints one node card with Core Graphics in node-local points (DESIGN §3), for both the
// per-frame vector path and the per-node bitmap cache of the drawn renderer (ADR 0015 option B).

#if canImport(UIKit)
    import CoreText
    import FlowEngine
    import UIKit

    /// How node shadows are produced (DESIGN §2.4 `shadow.node`); an ADR 0015 measurement axis.
    enum DrawnShadowMode: String, Sendable, CaseIterable {
        /// No shadow.
        case none
        /// `CGContext.setShadow` per layer per node — exact, and the expensive option.
        case vector
        /// One pre-rasterised shadow image per node height, blitted under the card.
        case image
    }

    /// Per-draw parameters of `DrawnNodePainter.paint`.
    struct DrawnPaintStyle {
        var shadow: DrawnShadowMode
        /// Device pixels per canvas point (viewport scale × screen scale): picks icon sizes and greeking.
        var pixelsPerPoint: CGFloat
        /// Multipliers from canvas points to the context's shadow base space: CG shadows ignore the CTM, and
        /// the offset's y sign depends on whether the base space is flipped (UIKit) or not (a bare bitmap).
        var shadowOffsetScale: CGFloat
        var shadowBlurScale: CGFloat
        /// Below this on-screen name size in pixels, text is drawn as bars instead of glyphs.
        var greekBelowPixels: CGFloat
    }

    /// Per-node state a paint needs besides the node: its index (text cache key), selection (DESIGN §3: 2 px
    /// `accent` ring) and connected ports.
    struct DrawnNodeState {
        var index: Int
        var selected: Bool
        var ports: DrawnPortState
    }

    /// What of a node's ports is connected (DESIGN §3: connected ports fill `borderStrong`).
    struct DrawnPortState: Equatable {
        var inputConnected = false
        var connectedOutputs: Set<FlowEngine.Port> = []
    }

    /// Paints nodes. Holds the node-local card paths (one set per node height) and the shadow images.
    @MainActor
    final class DrawnNodePainter {
        private struct Shapes {
            let card: CGPath
            let border: CGPath
            let stripe: CGPath
            let selection: CGPath
        }

        private(set) var palette: DrawnPalette
        let text: DrawnTextCache
        let icons: DrawnIconCache
        private var shapes: [CGFloat: Shapes] = [:]
        private var shadowImages: [CGFloat: CGImage] = [:]
        private let iconTilePath = CGPath(
            roundedRect: DrawnMetrics.iconTileRect,
            cornerWidth: DrawnMetrics.iconTileRadius,
            cornerHeight: DrawnMetrics.iconTileRadius,
            transform: nil
        )

        init(palette: DrawnPalette) {
            self.palette = palette
            text = DrawnTextCache(palette: palette)
            icons = DrawnIconCache(palette: palette)
        }

        func reset(palette: DrawnPalette) {
            self.palette = palette
            text.reset(palette: palette)
            icons.reset(palette: palette)
            shadowImages.removeAll()
        }

        /// Paints `node` with its frame's top-left corner at `origin` in user space. The context must be y-down
        /// with a flipped text matrix.
        func paint(
            _ node: CanvasNode,
            state: DrawnNodeState,
            at origin: CGPoint,
            style: DrawnPaintStyle,
            in ctx: CGContext
        ) {
            let height = node.frame.height
            let shapes = shapes(for: height)
            ctx.saveGState()
            ctx.translateBy(x: origin.x, y: origin.y)
            if !node.enabled {
                ctx.setAlpha(0.5)
            }
            paintCard(shapes, height: height, category: node.category, style: style, in: ctx)
            paintBorder(shapes, dashed: !node.enabled, in: ctx)
            paintIcon(node.type, style: style, in: ctx)
            paintText(text.text(for: state.index, node: node), style: style, in: ctx)
            paintBadge(node.badge, in: ctx)
            paintPorts(node, ports: state.ports, style: style, in: ctx)
            if state.selected {
                ctx.addPath(shapes.selection)
                ctx.setStrokeColor(palette.accent)
                ctx.setLineWidth(DrawnMetrics.selectionRingWidth)
                ctx.setLineDash(phase: 0, lengths: [])
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // MARK: Card

        private func paintCard(
            _ shapes: Shapes,
            height: CGFloat,
            category: ActionCategory,
            style: DrawnPaintStyle,
            in ctx: CGContext
        ) {
            switch style.shadow {
            case .none:
                break
            case .image:
                if let image = shadowImage(height: height) {
                    Self.drawImage(image, in: DrawnMetrics.localVisualBounds(height: height), ctx: ctx)
                }
            case .vector:
                ctx.saveGState()
                for layer in palette.nodeShadows {
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: layer.offsetY * style.shadowOffsetScale),
                        blur: layer.blur * style.shadowBlurScale,
                        color: layer.color
                    )
                    ctx.addPath(shapes.card)
                    ctx.setFillColor(palette.surfaceRaised)
                    ctx.fillPath()
                }
                ctx.restoreGState()
            }
            ctx.addPath(shapes.card)
            ctx.setFillColor(palette.surfaceRaised)
            ctx.fillPath()
            ctx.addPath(shapes.stripe)
            ctx.setFillColor(palette.category(category))
            ctx.fillPath()
            if height > DrawnMetrics.headerHeight {
                ctx.move(to: CGPoint(x: 0, y: DrawnMetrics.headerHeight))
                ctx.addLine(to: CGPoint(x: CanvasGeometry.nodeWidth, y: DrawnMetrics.headerHeight))
                ctx.setStrokeColor(palette.border)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
        }

        private func paintBorder(_ shapes: Shapes, dashed: Bool, in ctx: CGContext) {
            ctx.addPath(shapes.border)
            ctx.setStrokeColor(dashed ? palette.borderStrong : palette.border)
            ctx.setLineWidth(1)
            if dashed {
                ctx.setLineDash(phase: 0, lengths: [4, 3])
            }
            ctx.strokePath()
            if dashed {
                ctx.setLineDash(phase: 0, lengths: [])
            }
        }

        // MARK: Icon, text, badge

        private func paintIcon(_ type: ActionType, style: DrawnPaintStyle, in ctx: CGContext) {
            ctx.addPath(iconTilePath)
            ctx.setFillColor(palette.tile(type.category))
            ctx.fillPath()
            guard let image = icons.image(for: type, pixelsPerPoint: style.pixelsPerPoint) else { return }
            let tile = DrawnMetrics.iconTileRect
            let glyph = DrawnMetrics.iconGlyphSize
            Self.drawImage(
                image,
                in: CGRect(x: tile.midX - glyph / 2, y: tile.midY - glyph / 2, width: glyph, height: glyph),
                ctx: ctx
            )
        }

        private func paintText(_ text: DrawnNodeText, style: DrawnPaintStyle, in ctx: CGContext) {
            let x = DrawnMetrics.titleX
            if style.pixelsPerPoint * DrawnMetrics.nameSize < style.greekBelowPixels {
                paintGreeked(text, in: ctx)
                return
            }
            ctx.textPosition = CGPoint(x: x, y: text.nameBaseline)
            CTLineDraw(text.name, ctx)
            ctx.textPosition = CGPoint(x: x, y: text.subtitleBaseline)
            CTLineDraw(text.subtitle, ctx)
            if let footer = text.footer {
                ctx.textPosition = CGPoint(x: DrawnMetrics.contentLeft, y: text.footerBaseline)
                CTLineDraw(footer, ctx)
            }
        }

        /// Text too small to read becomes bars of the same width (level of detail, not in DESIGN §3).
        private func paintGreeked(_ text: DrawnNodeText, in ctx: CGContext) {
            let x = DrawnMetrics.titleX
            let nameHeight = DrawnMetrics.nameSize * 0.7
            let subtitleHeight = DrawnMetrics.subtitleSize * 0.6
            ctx.setFillColor(palette.greekPrimary)
            ctx.fill(CGRect(
                x: x, y: text.nameBaseline - nameHeight, width: text.nameWidth, height: nameHeight
            ))
            ctx.setFillColor(palette.greekSecondary)
            ctx.fill(CGRect(
                x: x, y: text.subtitleBaseline - subtitleHeight, width: text.subtitleWidth, height: subtitleHeight
            ))
            if text.footer != nil {
                ctx.fill(CGRect(
                    x: DrawnMetrics.contentLeft,
                    y: text.footerBaseline - subtitleHeight,
                    width: text.footerWidth,
                    height: subtitleHeight
                ))
            }
        }

        private func paintBadge(_ badge: CanvasBadge, in ctx: CGContext) {
            let rect = DrawnMetrics.badgeRect
            switch badge {
            case .never:
                let inset = DrawnMetrics.badgeRingWidth / 2
                ctx.addEllipse(in: rect.insetBy(dx: inset, dy: inset))
                ctx.setStrokeColor(palette.borderStrong)
                ctx.setLineWidth(DrawnMetrics.badgeRingWidth)
                ctx.strokePath()
            case .ok, .error, .running:
                ctx.addEllipse(in: rect)
                ctx.setFillColor(badge == .ok ? palette.success : badge == .error ? palette.danger : palette.accent)
                ctx.fillPath()
            }
        }

        // MARK: Ports

        private func paintPorts(_ node: CanvasNode, ports: DrawnPortState, style: DrawnPaintStyle, in ctx: CGContext) {
            let origin = node.frame.origin
            if let input = node.inputPort {
                paintPort(local(input, origin), connected: ports.inputConnected, isError: false, in: ctx)
            }
            let regular = node.outputPorts.keys.filter { $0 != .error }
            let labelled = regular.count > 1
            let greek = style.pixelsPerPoint * DrawnMetrics.portLabelSize < style.greekBelowPixels
            for (port, center) in node.outputPorts {
                let point = local(center, origin)
                paintPort(point, connected: ports.connectedOutputs.contains(port), isError: port == .error, in: ctx)
                guard labelled || port == .error, !greek else { continue }
                let line = text.portLabel(port)
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                ctx.textPosition = CGPoint(
                    x: point.x - width / 2,
                    y: point.y + DrawnMetrics.portLabelDrop + DrawnMetrics.portLabelSize
                )
                CTLineDraw(line, ctx)
            }
        }

        private func paintPort(_ center: CGPoint, connected: Bool, isError: Bool, in ctx: CGContext) {
            let radius = (CanvasGeometry.portSize - DrawnMetrics.portRingWidth) / 2
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            ctx.addEllipse(in: rect)
            ctx.setFillColor(connected ? (isError ? palette.danger : palette.borderStrong) : palette.surfaceRaised)
            ctx.setStrokeColor(isError ? palette.danger : palette.borderStrong)
            ctx.setLineWidth(DrawnMetrics.portRingWidth)
            ctx.drawPath(using: .fillStroke)
        }

        private func local(_ point: CGPoint, _ origin: CGPoint) -> CGPoint {
            CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        }

        // MARK: Cached shapes

        private func shapes(for height: CGFloat) -> Shapes {
            if let cached = shapes[height] {
                return cached
            }
            let width = CanvasGeometry.nodeWidth
            let radius = CanvasGeometry.nodeCornerRadius
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let card = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            let stripeRect = CGPath(
                rect: CGRect(x: 0, y: 0, width: CanvasGeometry.nodeStripeWidth, height: height), transform: nil
            )
            let ring = rect.insetBy(dx: -1, dy: -1)
            let made = Shapes(
                card: card,
                border: CGPath(
                    roundedRect: rect.insetBy(dx: 0.5, dy: 0.5),
                    cornerWidth: radius - 0.5,
                    cornerHeight: radius - 0.5,
                    transform: nil
                ),
                stripe: card.intersection(stripeRect),
                selection: CGPath(roundedRect: ring, cornerWidth: radius + 1, cornerHeight: radius + 1, transform: nil)
            )
            shapes[height] = made
            return made
        }

        /// `shadow.node` pre-rasterised at 2 px/pt for one node height; blurry by nature, so one resolution
        /// serves every zoom level.
        private func shadowImage(height: CGFloat) -> CGImage? {
            if let image = shadowImages[height] {
                return image
            }
            let bounds = DrawnMetrics.localVisualBounds(height: height)
            let shapes = shapes(for: height)
            let image = DrawnBitmap.render(bounds: bounds, pixelsPerPoint: 2) { ctx in
                for layer in palette.nodeShadows {
                    ctx.setShadow(
                        offset: CGSize(width: 0, height: -layer.offsetY * 2), blur: layer.blur * 2, color: layer.color
                    )
                    ctx.addPath(shapes.card)
                    ctx.setFillColor(palette.surfaceRaised)
                    ctx.fillPath()
                }
            }
            shadowImages[height] = image
            return image
        }

        /// Draws `image` upright into `rect` of a y-down context.
        static func drawImage(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
            ctx.saveGState()
            ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: rect)
            ctx.restoreGState()
        }
    }
#endif
