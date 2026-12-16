// LayerTreeStyle — DESIGN §2.1/§2.4 tokens resolved to Core Animation values for one appearance, plus the
// node-interior metrics and icon tiles `NodeLayer` draws (ADR 0015 option A, task 2.5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// `CanvasPalette` colours resolved to `CGColor` for one trait collection (DESIGN §2.4). Core Animation
    /// takes `CGColor`, which does not follow the appearance on its own, so the renderer rebuilds this when
    /// the user interface style changes and re-applies it to every layer.
    struct LayerTreeStyle {
        let surfaceSunken: CGColor
        let surfaceRaised: CGColor
        let border: CGColor
        let borderStrong: CGColor
        let textPrimary: CGColor
        let textSecondary: CGColor
        let accent: CGColor
        let accentSoft: CGColor
        let danger: CGColor
        let warning: CGColor
        let success: CGColor
        let gridDot: CGColor
        let edge: CGColor
        let isDark: Bool
        /// `shadow.node` (DESIGN §2.4) collapsed to one Core Animation shadow: 6% + 6% light, 40% + 30% dark.
        let shadowOpacity: Float
        /// `shadow.drag` = 0 8 24 black 18% (dark 60%).
        let dragShadowOpacity: Float
        private let categories: [ActionCategory: CGColor]
        private let categoryTiles: [ActionCategory: CGColor]

        init(traits: UITraitCollection) {
            func resolve(_ color: UIColor) -> CGColor {
                color.resolvedColor(with: traits).cgColor
            }
            surfaceSunken = resolve(CanvasPalette.surfaceSunken)
            surfaceRaised = resolve(CanvasPalette.surfaceRaised)
            border = resolve(CanvasPalette.border)
            borderStrong = resolve(CanvasPalette.borderStrong)
            textPrimary = resolve(CanvasPalette.textPrimary)
            textSecondary = resolve(CanvasPalette.textSecondary)
            accent = resolve(CanvasPalette.accent)
            accentSoft = resolve(CanvasPalette.accentSoft)
            danger = resolve(CanvasPalette.danger)
            warning = resolve(CanvasPalette.warning)
            success = resolve(CanvasPalette.success)
            gridDot = resolve(CanvasPalette.gridDot)
            edge = resolve(CanvasPalette.edge)
            isDark = traits.userInterfaceStyle == .dark
            shadowOpacity = isDark ? 0.45 : 0.10
            dragShadowOpacity = isDark ? 0.60 : 0.18
            var categories: [ActionCategory: CGColor] = [:]
            var tiles: [ActionCategory: CGColor] = [:]
            for category in ActionCategory.allCases {
                let color = CanvasPalette.category(category).resolvedColor(with: traits)
                categories[category] = color.cgColor
                tiles[category] = color.withAlphaComponent(0.16).cgColor
            }
            self.categories = categories
            categoryTiles = tiles
        }

        /// `cat.*` (DESIGN §2.4).
        func category(_ category: ActionCategory) -> CGColor {
            categories[category] ?? borderStrong
        }

        /// The icon tile fill: category colour at 16% (DESIGN §3).
        func categoryTile(_ category: ActionCategory) -> CGColor {
            categoryTiles[category] ?? border
        }

        /// The footer's text colour: the run's error in `danger`, a waiting Approval's words or a listening Webhook
        /// trigger's in `accent` (D-142, D-180),
        /// else `textSecondary`.
        func footer(_ node: CanvasNode) -> CGColor {
            if node.errorMessage != nil {
                return danger
            }
            return node.badge == .waiting || node.isListening ? accent : textSecondary
        }

        /// The badge fill and ring for a last-run state (DESIGN §3): `never` is a hollow `borderStrong` ring.
        func badge(_ badge: CanvasBadge) -> (fill: CGColor?, ring: CGColor) {
            switch badge {
            case .never: (nil, borderStrong)
            case .ok: (success, success)
            case .error: (danger, danger)
            case .running: (accent, accent)
            case .waiting: (nil, accent)
            }
        }
    }

    /// Node-interior metrics taken from `mockups/shared/node.css`, the Phase 0 source DESIGN §3 was validated
    /// in: 10 pt vertical / 12 pt horizontal header padding (+ the 4 pt stripe), 8 pt gaps, `lh.tight` lines.
    enum NodeMetrics {
        static let paddingX = CanvasGeometry.nodePaddingX
        static let gap = CanvasGeometry.nodeGap
        static let contentLeft = CanvasGeometry.nodeStripeWidth + paddingX
        static let tileRadius: CGFloat = 6
        static let glyphPointSize: CGFloat = 13
        static let nameSize: CGFloat = 13
        /// The size `CanvasSubtitles` measures with (D-93), so the measured line and the drawn line agree.
        static let subtitleSize: CGFloat = CanvasSubtitles.fontSize
        static let portLabelSize: CGFloat = 10
        static let nameLineHeight: CGFloat = 16
        static let subtitleLineHeight: CGFloat = 14
        static let subtitleGap: CGFloat = 2
        static let badgeSize: CGFloat = 8
        static let badgeRing: CGFloat = 1.5
        /// The waiting badge's hollow ring (D-142: 2 pt `accent`, no pulse).
        static let waitingRing: CGFloat = 2
        static let portRing: CGFloat = 2
        /// `port-label` sits 12 pt below the port's top edge (node.css).
        static let portLabelTop: CGFloat = 7
        static let portLabelWidth: CGFloat = 48
        static let selectionRing: CGFloat = 2
        static let footerTop: CGFloat = 6
        /// Width of the run-duration label on the subtitle line (DESIGN §9).
        static let durationWidth = CanvasGeometry.durationLabelWidth
        /// The drop-target halo (DESIGN §3: accent ring + 6 pt `accentSoft` halo).
        static let dropHalo: CGFloat = 6
        /// The running badge pulse grows 5 pt around the 8 pt badge (node.css `node-pulse`).
        static let pulseSpread: CGFloat = 5

        static var titleLeft: CGFloat {
            CanvasGeometry.titleLeft
        }

        static var badgeLeft: CGFloat {
            CanvasGeometry.nodeWidth - paddingX - badgeSize
        }

        /// The badge's top edge: centred on the name line.
        static var badgeTop: CGFloat {
            let titleTop = (CanvasGeometry.nodeMinHeight - nameLineHeight - subtitleGap - subtitleLineHeight) / 2
            return titleTop + nameLineHeight / 2 - badgeSize / 2
        }
    }

    /// Fonts for node text (DESIGN §2.1). Node text does not follow Dynamic Type; it scales with zoom.
    @MainActor
    enum NodeFonts {
        static let name = UIFont.systemFont(ofSize: NodeMetrics.nameSize, weight: .semibold)
        static let subtitle = UIFont.systemFont(ofSize: NodeMetrics.subtitleSize, weight: .regular)
        static let portLabel = UIFont.systemFont(ofSize: NodeMetrics.portLabelSize, weight: .medium)
        static let duration = UIFont.monospacedDigitSystemFont(ofSize: NodeMetrics.portLabelSize, weight: .regular)
    }

    /// Edge stroke colour for a run style (DESIGN §4, D-23).
    extension LayerTreeStyle {
        func edgeColor(_ color: CanvasEdgeRunStyle.Color) -> CGColor {
            switch color {
            case .normal: edge
            case .accent: accent
            case .danger: danger
            case .warning: warning
            }
        }
    }

    /// Pre-rendered 26×26 icon tiles (16% category fill + category glyph, DESIGN §3), one bitmap per action
    /// type and appearance, rendered once at 6× (2× screen × 300% `zoom.max`) so they stay sharp at every zoom
    /// without re-rasterising. Eleven types × two appearances ≈ 2 MB.
    @MainActor
    enum NodeIconTiles {
        static let renderScale: CGFloat = 6
        private static var cache: [String: CGImage] = [:]

        static func tile(for type: ActionType, style: LayerTreeStyle) -> CGImage? {
            let key = "\(type.rawValue)-\(style.isDark)"
            if let cached = cache[key] {
                return cached
            }
            let image = render(type: type, style: style)
            cache[key] = image
            return image
        }

        private static func render(type: ActionType, style: LayerTreeStyle) -> CGImage? {
            let size = CGSize(width: CanvasGeometry.iconTileSize, height: CanvasGeometry.iconTileSize)
            let format = UIGraphicsImageRendererFormat()
            format.scale = renderScale
            format.opaque = false
            let tint = UIColor(cgColor: style.category(type.category))
            let config = UIImage.SymbolConfiguration(pointSize: NodeMetrics.glyphPointSize, weight: .semibold)
            let glyph = UIImage(systemName: ActionSymbols.name(for: type), withConfiguration: config)?
                .withTintColor(tint, renderingMode: .alwaysOriginal)
            let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let rect = CGRect(origin: .zero, size: size)
                context.cgContext.setFillColor(style.categoryTile(type.category))
                context.cgContext.addPath(
                    CGPath(
                        roundedRect: rect,
                        cornerWidth: NodeMetrics.tileRadius,
                        cornerHeight: NodeMetrics.tileRadius,
                        transform: nil
                    )
                )
                context.cgContext.fillPath()
                if let glyph {
                    let origin = CGPoint(
                        x: (size.width - glyph.size.width) / 2,
                        y: (size.height - glyph.size.height) / 2
                    )
                    glyph.draw(at: origin)
                }
            }
            return image.cgImage
        }
    }
#endif
