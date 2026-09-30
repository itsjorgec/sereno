// DrawnPalette — DESIGN §2.4 colours resolved to `CGColor` for one trait collection, so the drawn renderer
// (ADR 0015 option B) never resolves a dynamic `UIColor` inside `draw(_:)`.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Every colour one frame of the drawn canvas needs, resolved once per appearance (DESIGN §2.4).
    struct DrawnPalette {
        let surfaceSunken: CGColor
        let surfaceRaised: CGColor
        let border: CGColor
        let borderStrong: CGColor
        let textPrimary: CGColor
        let textSecondary: CGColor
        let accent: CGColor
        let danger: CGColor
        let success: CGColor
        let gridDot: CGColor
        let edge: CGColor
        /// Category stripe and icon glyph colours, by category.
        let category: [ActionCategory: CGColor]
        /// Icon tile fill: category colour at 16% (DESIGN §3).
        let categoryTile: [ActionCategory: CGColor]
        /// `shadow.node` — two layers, light or dark alphas (DESIGN §2.4).
        let nodeShadows: [DrawnShadowLayer]
        /// Greeked-text bars at low zoom (text too small to read).
        let greekPrimary: CGColor
        let greekSecondary: CGColor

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
            danger = resolve(CanvasPalette.danger)
            success = resolve(CanvasPalette.success)
            gridDot = resolve(CanvasPalette.gridDot)
            edge = resolve(CanvasPalette.edge)
            var category: [ActionCategory: CGColor] = [:]
            var tile: [ActionCategory: CGColor] = [:]
            for item in ActionCategory.allCases {
                let color = CanvasPalette.category(item).resolvedColor(with: traits)
                category[item] = color.cgColor
                tile[item] = color.withAlphaComponent(0.16).cgColor
            }
            self.category = category
            categoryTile = tile
            let dark = traits.userInterfaceStyle == .dark
            nodeShadows = [
                DrawnShadowLayer(offsetY: 1, blur: 2, color: UIColor(white: 0, alpha: dark ? 0.40 : 0.06).cgColor),
                DrawnShadowLayer(offsetY: 2, blur: 8, color: UIColor(white: 0, alpha: dark ? 0.30 : 0.06).cgColor),
            ]
            greekPrimary = resolve(CanvasPalette.textPrimary.withAlphaComponent(0.35))
            greekSecondary = resolve(CanvasPalette.textSecondary.withAlphaComponent(0.25))
        }

        func category(_ item: ActionCategory) -> CGColor {
            category[item] ?? borderStrong
        }

        func tile(_ item: ActionCategory) -> CGColor {
            categoryTile[item] ?? border
        }
    }

    /// One drop-shadow layer in canvas points (DESIGN §2.4 "Shadows").
    struct DrawnShadowLayer {
        let offsetY: CGFloat
        let blur: CGFloat
        let color: CGColor
    }
#endif
