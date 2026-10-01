// CanvasRenderer — the interface the perf harness drives (PRD §11.11, ADR 0015); `LayerTreeRenderer` is the
// one implementation. Catalyst only: UIKit is unavailable to a plain macOS `swift build`, which compiles this file
// to nothing (ADR 0016).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// What the cursor is over, in canvas terms (DESIGN §3–§5).
    public enum CanvasHit: Sendable, Hashable {
        case none
        case node(Slug)
        case inputPort(Slug)
        case outputPort(Slug, FlowEngine.Port)
        case edge(Edge)
    }

    /// A renderer owns one `UIView` that draws a `CanvasScene` under a `CanvasViewport`.
    ///
    /// Contract (what the harness measures):
    /// - `init(scene:)` may do all the up-front work it wants (layers, caches, rasterisation); the harness
    ///   measures first paint from the moment before this call to the first frame on screen.
    /// - Setting `viewport` is the pan/zoom path. It is called once per display-link tick during scripted pan
    ///   and zoom and must return synchronously; whatever it schedules must be on screen by the next frame.
    /// - `hitTest` is called with a point in `view` coordinates, 10 000 times in a loop, and must not touch
    ///   the layer tree in a way that causes layout or display.
    /// - `moveNode` moves one node (canvas points); only that node and its edges may redraw (PRD §11.11:
    ///   "only dirty nodes redraw").
    /// - `setSelection` restyles nodes (2 px accent ring, DESIGN §3); it is the dirty-state path.
    /// - `nodeFrame` reports the renderer's current frame for a node (after moves).
    @MainActor
    public protocol CanvasRenderer: AnyObject {
        /// Stable id used by `--perf-canvas <id>` and the report (`layers`).
        static var identifier: String { get }
        static var displayName: String { get }

        init(scene: CanvasScene)

        var view: UIView { get }
        var scene: CanvasScene { get }
        var viewport: CanvasViewport { get set }

        func hitTest(_ pointInView: CGPoint) -> CanvasHit
        func setSelection(_ selection: Set<Slug>)
        func moveNode(_ slug: Slug, to origin: CGPoint)
        func nodeFrame(_ slug: Slug) -> CGRect?
    }

    /// The renderers the harness can drive, by id. ADR 0015 (decided 2026-09-30) kept the layer tree; the
    /// single-drawn-layer prototype was deleted after measurement.
    @MainActor
    public enum CanvasRenderers {
        public static let all: [any CanvasRenderer.Type] = [LayerTreeRenderer.self]

        public static func make(identifier: String, scene: CanvasScene) -> (any CanvasRenderer)? {
            all.first { $0.identifier == identifier }.map { $0.init(scene: scene) }
        }
    }

    /// DESIGN §2.4 colours as `UIColor`, resolved from the same asset catalog `DesignTokens.Colors` uses.
    public enum CanvasPalette {
        public static let surfaceSunken = color("surfaceSunken", fallback: .systemGroupedBackground)
        public static let surfaceRaised = color("surfaceRaised", fallback: .secondarySystemGroupedBackground)
        public static let border = color("border", fallback: .separator)
        public static let borderStrong = color("borderStrong", fallback: .opaqueSeparator)
        public static let textPrimary = color("textPrimary", fallback: .label)
        public static let textSecondary = color("textSecondary", fallback: .secondaryLabel)
        public static let accent = color("accent", fallback: .systemBlue)
        public static let accentSoft = color("accentSoft", fallback: .systemBlue.withAlphaComponent(0.12))
        public static let danger = color("danger", fallback: .systemRed)
        public static let warning = color("warning", fallback: .systemOrange)
        public static let surface = color("surface", fallback: .systemBackground)
        public static let textTertiary = color("textTertiary", fallback: .tertiaryLabel)
        public static let success = color("success", fallback: .systemGreen)
        public static let gridDot = color("gridDot", fallback: .separator)
        public static let edge = color("edge", fallback: .opaqueSeparator)

        public static func category(_ category: ActionCategory) -> UIColor {
            switch category {
            case .trigger: color("catTrigger", fallback: .systemOrange)
            case .device: color("catDevice", fallback: .systemGreen)
            case .logic: color("catLogic", fallback: .systemPurple)
            case .data: color("catData", fallback: .systemIndigo)
            case .io: color("catIO", fallback: .systemTeal)
            }
        }

        private static func color(_ name: String, fallback: UIColor) -> UIColor {
            UIColor(named: name, in: .module, compatibleWith: nil) ?? fallback
        }
    }
#endif
