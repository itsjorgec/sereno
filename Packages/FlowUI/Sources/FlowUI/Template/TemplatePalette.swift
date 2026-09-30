// TemplatePalette — DESIGN §2.4 colours as `UIColor` for the UIKit template editor, resolved from the asset
// catalog `DesignTokens.Colors` uses (like `CanvasPalette`). Catalyst only.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// The template editor's colours and metrics (DESIGN §2, §8).
    @MainActor
    enum TemplatePalette {
        /// `accent` follows the system accent in the app (DESIGN §2.4), as `DesignTokens.Colors.accent` does.
        static let accent = UIColor.tintColor
        /// `accentSoft`: accent at 12% (light) / 20% (dark).
        static let accentSoft = UIColor { traits in
            accent.resolvedColor(with: traits).withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.20 : 0.12)
        }

        static let surfaceRaised = color("surfaceRaised", fallback: .secondarySystemBackground)
        static let surfaceActive = color("surfaceActive", fallback: .tertiarySystemFill)
        static let border = color("border", fallback: .separator)
        static let textPrimary = color("textPrimary", fallback: .label)
        static let textSecondary = color("textSecondary", fallback: .secondaryLabel)
        static let textTertiary = color("textTertiary", fallback: .tertiaryLabel)
        static let warning = color("warning", fallback: .systemOrange)
        static let warningSoft = color("warningSoft", fallback: .systemOrange.withAlphaComponent(0.14))
        static let danger = color("danger", fallback: .systemRed)

        /// Template text: monospace 12 pt (DESIGN §8).
        static let font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        /// Hover popover expression line: mono 11 pt (mockup 02 `.pp-expr`).
        static let smallMonoFont = UIFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        /// Hover popover meta line: `fs.sm`.
        static let metaFont = UIFont.systemFont(ofSize: DesignTokens.Typography.fsSM)

        /// The foreground and fill of a pill state (DESIGN §8 "Template editor").
        static func colors(for state: PillState) -> (text: UIColor, fill: UIColor) {
            switch state {
            case .resolved: (accent, accentSoft)
            case .offPath: (textTertiary, surfaceActive)
            case .unknown: (warning, warningSoft)
            }
        }

        private static func color(_ name: String, fallback: UIColor) -> UIColor {
            UIColor(named: name, in: .module, compatibleWith: nil) ?? fallback
        }
    }
#endif
