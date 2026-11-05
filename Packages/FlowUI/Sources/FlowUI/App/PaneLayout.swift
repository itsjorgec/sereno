// PaneLayout — pane sizes and collapsed states (D-19, D-28, DESIGN §2.2), persisted under `ui.*`. "Per window"
// (PRD §11.1) waits for a second window to exist (ADR 0027 §1).

import CoreGraphics
import Foundation

/// Sizes and visibility of the sidebar, inspector and runs drawer.
public struct PaneLayout: Sendable, Hashable {
    public var sidebarWidth: CGFloat = PaneLayout.sidebarDefault
    public var inspectorWidth: CGFloat = PaneLayout.inspectorDefault
    public var drawerHeight: CGFloat = PaneLayout.drawerDefault
    /// ⌘1.
    public var sidebarCollapsed = false
    /// ⌘2.
    public var inspectorCollapsed = false
    /// ⌘3; closed by default (DESIGN §9).
    public var drawerOpen = false

    public init() {}

    public static let sidebarDefault = DesignTokens.Metrics.sidebarWidth
    public static let inspectorDefault = DesignTokens.Metrics.inspectorWidth
    public static let drawerDefault = DesignTokens.Metrics.drawerHeight
    public static let sidebarRange = DesignTokens.Metrics.PaneLimits.sidebar
    public static let inspectorRange = DesignTokens.Metrics.PaneLimits.inspector

    /// The drawer's range in a window `windowHeight` tall: 160 pt to 60% of the window (D-19).
    public static func drawerRange(windowHeight: CGFloat) -> ClosedRange<CGFloat> {
        let minimum = DesignTokens.Metrics.PaneLimits.drawerMin
        return minimum ... max(minimum, windowHeight * DesignTokens.Metrics.PaneLimits.drawerMaxFraction)
    }

    static func clamp(_ value: CGFloat, to range: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: Visibility rules

    /// The drawer belongs to the Flows section (D-76): its toggle, ⌘3 and the drawer itself exist only there.
    public static func drawerAvailable(in section: AppSection) -> Bool {
        section == .flows
    }

    /// The drawer is on screen in `section` (D-76): Flows is selected and the remembered `drawerOpen` is set.
    /// Other sections hide it without touching `drawerOpen`, so returning to Flows restores it.
    public func showsDrawer(in section: AppSection) -> Bool {
        Self.drawerAvailable(in: section) && drawerOpen
    }

    /// The toolbar's "Flows ▾" chooser shows only while the sidebar (and its Flows list) is collapsed (D-77).
    public var showsFlowChooser: Bool {
        sidebarCollapsed
    }

    // MARK: Persistence

    enum Key {
        static let sidebarWidth = "ui.sidebar.width"
        static let inspectorWidth = "ui.inspector.width"
        static let drawerHeight = "ui.drawer.height"
        static let sidebarCollapsed = "ui.sidebar.collapsed"
        static let inspectorCollapsed = "ui.inspector.collapsed"
        static let drawerOpen = "ui.drawer.open"
    }

    /// The stored layout, every size clamped to its limits (a hand-edited default cannot break the window).
    public static func load(from defaults: UserDefaults) -> PaneLayout {
        var layout = PaneLayout()
        if let value = defaults.object(forKey: Key.sidebarWidth) as? Double {
            layout.sidebarWidth = clamp(CGFloat(value), to: sidebarRange)
        }
        if let value = defaults.object(forKey: Key.inspectorWidth) as? Double {
            layout.inspectorWidth = clamp(CGFloat(value), to: inspectorRange)
        }
        if let value = defaults.object(forKey: Key.drawerHeight) as? Double {
            layout.drawerHeight = max(CGFloat(value), DesignTokens.Metrics.PaneLimits.drawerMin)
        }
        layout.sidebarCollapsed = defaults.bool(forKey: Key.sidebarCollapsed)
        layout.inspectorCollapsed = defaults.bool(forKey: Key.inspectorCollapsed)
        layout.drawerOpen = defaults.bool(forKey: Key.drawerOpen)
        return layout
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(Double(sidebarWidth), forKey: Key.sidebarWidth)
        defaults.set(Double(inspectorWidth), forKey: Key.inspectorWidth)
        defaults.set(Double(drawerHeight), forKey: Key.drawerHeight)
        defaults.set(sidebarCollapsed, forKey: Key.sidebarCollapsed)
        defaults.set(inspectorCollapsed, forKey: Key.inspectorCollapsed)
        defaults.set(drawerOpen, forKey: Key.drawerOpen)
    }
}

/// The resize-handle arithmetic (D-28): drag, arrow nudge and clamping, shared by every handle.
public enum ResizeMath {
    /// The size after dragging the handle by `translation` from a pane that was `start` wide. `direction` is +1
    /// when dragging right/down grows the pane (sidebar), −1 when it shrinks it (inspector, drawer).
    public static func resized(
        from start: CGFloat,
        translation: CGFloat,
        direction: CGFloat,
        in range: ClosedRange<CGFloat>
    ) -> CGFloat {
        PaneLayout.clamp(start + translation * direction, to: range)
    }

    /// One arrow-key nudge (10 pt, DESIGN §2.5).
    public static func nudged(_ size: CGFloat, by steps: CGFloat, in range: ClosedRange<CGFloat>) -> CGFloat {
        PaneLayout.clamp(size + steps * DesignTokens.Metrics.resizeNudge, to: range)
    }
}
