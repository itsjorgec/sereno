// CanvasCommands — the toolbar's handle on the canvas (DESIGN §5: the zoom percentage and its Fit / 100% /
// 50% / 200% menu, ⌘0, ⌘+/⌘−). UIKit-free so the SwiftUI shell builds on plain macOS; the Catalyst
// `CanvasController` attaches itself as the target.

import CoreGraphics
import FlowEngine
import Observation

/// What `CanvasCommands` forwards to (the `CanvasController` on Catalyst).
@MainActor
public protocol CanvasCommandTarget: AnyObject {
    func fitToScreen(animated: Bool)
    func zoomIn()
    func zoomOut()
    func zoom(to scale: CGFloat, animated: Bool)
    func center(on slug: Slug, animated: Bool)
}

/// A small proxy the toolbar holds and passes to `CanvasView`; `zoomScale` is read back for the zoom
/// percentage (updated at most every 100 ms during gestures).
@MainActor
@Observable
public final class CanvasCommands {
    /// The canvas zoom, 0.10–3.00.
    public private(set) var zoomScale: CGFloat = 1

    @ObservationIgnored weak var target: (any CanvasCommandTarget)?

    public init() {}

    /// The zoom as the toolbar shows it ("42%").
    public var zoomPercentText: String {
        "\(Int((zoomScale * 100).rounded()))%"
    }

    /// ⌘0: fit, capped at 100%, animated 240 ms (D-03).
    public func fitToScreen() {
        target?.fitToScreen(animated: true)
    }

    public func zoomIn() {
        target?.zoomIn()
    }

    public func zoomOut() {
        target?.zoomOut()
    }

    /// 100% / 50% / 200% from the zoom menu, ⌘⇧0.
    public func zoom(to scale: CGFloat) {
        target?.zoom(to: scale, animated: true)
    }

    /// ⌘F find: select-and-centre happens through the host; this centres.
    public func center(on slug: Slug) {
        target?.center(on: slug, animated: true)
    }

    func zoomDidChange(_ scale: CGFloat) {
        if scale != zoomScale {
            zoomScale = scale
        }
    }
}
