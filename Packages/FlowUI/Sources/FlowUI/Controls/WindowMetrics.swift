// WindowMetrics — the app window's size as sheets need it. A SwiftUI sheet proposes its own form-sheet size, not
// the window's, so sheets that must never be taller than the window (the panel editor, D-66; the Add table and
// Import sheets) read the key window here and clamp themselves.

import CoreGraphics
#if canImport(UIKit)
    import UIKit
#endif

@MainActor
enum WindowMetrics {
    /// The height of the app's window: the foreground scene's key window, else the minimum window height (also
    /// where UIKit is absent).
    static var windowHeight: CGFloat {
        #if canImport(UIKit)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
            return window?.bounds.height ?? DesignTokens.Metrics.minimumWindow.height
        #else
            return DesignTokens.Metrics.minimumWindow.height
        #endif
    }
}
