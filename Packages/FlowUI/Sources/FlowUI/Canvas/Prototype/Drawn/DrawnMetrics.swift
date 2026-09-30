// DrawnMetrics — node anatomy offsets the drawn renderer (ADR 0015 option B) paints with, in node-local points
// (DESIGN §3; `mockups/shared/node.css` is the reference the numbers are read from).

#if canImport(UIKit)
    import CoreGraphics

    /// Node-local layout of one node card (DESIGN §3). The origin is the node frame's top-left corner.
    enum DrawnMetrics {
        /// Header height: the card's minimum height (DESIGN §2.2 `node.minH`).
        static let headerHeight = CanvasGeometry.nodeMinHeight
        /// Left inset of the header content: the 4 pt stripe plus `sp.3` (node.css `.node-header`).
        static let contentLeft: CGFloat = CanvasGeometry.nodeStripeWidth + 12
        /// Right inset of the header content (`sp.3`).
        static let contentRight: CGFloat = 12
        /// Gap between icon, title column and badge (`sp.2`).
        static let gap: CGFloat = 8
        /// Icon tile corner radius (`r.control`) and glyph box (node.css `.node-icon svg`).
        static let iconTileRadius: CGFloat = 6
        static let iconGlyphSize: CGFloat = 15
        /// Last-run badge (node.css `.node-badge`).
        static let badgeSize: CGFloat = 8
        static let badgeRingWidth: CGFloat = 1.5
        /// Title column width: what is left of 280 pt after insets, icon, badge and two gaps.
        static let titleWidth: CGFloat = CanvasGeometry.nodeWidth - contentLeft - CanvasGeometry.iconTileSize
            - gap - gap - badgeSize - contentRight
        /// Font sizes (DESIGN §2.1: `fs.md` names, `fs.sm` subtitles and footers, `fs.xs` port labels).
        static let nameSize: CGFloat = 13
        static let subtitleSize: CGFloat = 11
        static let portLabelSize: CGFloat = 10
        /// `lh.tight`.
        static let lineHeightFactor: CGFloat = 1.2
        /// Gap between name and subtitle (node.css `.node-subtitle { margin-top: 2px }`).
        static let subtitleGap: CGFloat = 2
        /// Footer text top padding under the header (node.css `.node-footer`).
        static let footerTopPadding: CGFloat = 4
        /// Port ring stroke (node.css `.port { border: 2px }`).
        static let portRingWidth: CGFloat = 2
        /// Port label top, measured from the port centre (node.css `.port-label { top: 12px }` on a 10 pt box).
        static let portLabelDrop: CGFloat = 7
        /// Selection ring (DESIGN §2.4: 2 px `accent`, no fill).
        static let selectionRingWidth: CGFloat = 2
        /// How far a node's pixels reach outside its frame: the `shadow.node` blur and the selection ring on
        /// three sides, the port labels below.
        static let shadowOutset: CGFloat = 12
        static let labelOutset: CGFloat = 26

        /// The canvas rect a node paints into, shadow and port labels included.
        static func visualBounds(of frame: CGRect) -> CGRect {
            CGRect(
                x: frame.minX - shadowOutset,
                y: frame.minY - shadowOutset,
                width: frame.width + 2 * shadowOutset,
                height: frame.height + shadowOutset + labelOutset
            )
        }

        /// The node-local rect `visualBounds` covers (origin negative).
        static func localVisualBounds(height: CGFloat) -> CGRect {
            visualBounds(of: CGRect(x: 0, y: 0, width: CanvasGeometry.nodeWidth, height: height))
        }

        static var iconTileRect: CGRect {
            let size = CanvasGeometry.iconTileSize
            return CGRect(x: contentLeft, y: (headerHeight - size) / 2, width: size, height: size)
        }

        static var badgeRect: CGRect {
            CGRect(
                x: CanvasGeometry.nodeWidth - contentRight - badgeSize,
                y: (headerHeight - badgeSize) / 2,
                width: badgeSize,
                height: badgeSize
            )
        }

        static var titleX: CGFloat {
            contentLeft + CanvasGeometry.iconTileSize + gap
        }

        /// Top of the name line box: the two-line title block is centred in the header.
        static var nameLineTop: CGFloat {
            let block = (nameSize + subtitleSize) * lineHeightFactor + subtitleGap
            return (headerHeight - block) / 2
        }

        static var subtitleLineTop: CGFloat {
            nameLineTop + nameSize * lineHeightFactor + subtitleGap
        }

        static var footerLineTop: CGFloat {
            headerHeight + footerTopPadding
        }
    }
#endif
