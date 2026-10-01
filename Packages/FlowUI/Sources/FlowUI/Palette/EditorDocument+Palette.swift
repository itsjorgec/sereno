// EditorDocument+Palette — the document's side of task 6.13: auto-layout as one undoable move, the canvas options
// persisted under `ui.canvas.options`, and "select and centre" for find. The canvas hears about options and
// centre requests through the document's observable `canvasOptionsVersion` and `centerRequest` (`CanvasView`
// tracks them); the options themselves live in `UserDefaults`.

import CoreGraphics
import FlowEngine
import Foundation

/// A request to centre the canvas on a node; `token` increases with every request so the canvas can tell a new
/// request from one it already applied, even for the same slug.
public struct CenterRequest: Sendable, Hashable {
    public let slug: Slug
    public let token: Int
}

/// `CanvasOptions` as stored: the four fields, as JSON.
struct StoredCanvasOptions: Codable {
    var showGrid: Bool
    var snapToGrid: Bool
    var showMinimap: Bool
    var levelOfDetailZoom: Double

    init(_ options: CanvasOptions) {
        showGrid = options.showGrid
        snapToGrid = options.snapToGrid
        showMinimap = options.showMinimap
        levelOfDetailZoom = Double(options.levelOfDetailZoom)
    }

    var options: CanvasOptions {
        var options = CanvasOptions()
        options.showGrid = showGrid
        options.snapToGrid = snapToGrid
        options.showMinimap = showMinimap
        options.levelOfDetailZoom = CGFloat(levelOfDetailZoom)
        return options
    }
}

public extension EditorDocument {
    internal static let canvasOptionsKey = "ui.canvas.options"

    // MARK: Canvas options

    /// The options as persisted; `nil` before any change.
    var storedCanvasOptions: CanvasOptions? {
        guard let data = defaults.data(forKey: Self.canvasOptionsKey),
              let stored = try? JSONDecoder().decode(StoredCanvasOptions.self, from: data)
        else { return nil }
        return stored.options
    }

    /// The persisted options, or the defaults.
    var canvasOptions: CanvasOptions {
        storedCanvasOptions ?? CanvasOptions()
    }

    func optionsChanged(_ options: CanvasOptions) {
        guard options != canvasOptions || storedCanvasOptions == nil else { return }
        if let data = try? JSONEncoder().encode(StoredCanvasOptions(options)) {
            defaults.set(data, forKey: Self.canvasOptionsKey)
        }
        canvasOptionsVersion += 1
    }

    /// View menu and palette toggles (Show Grid, Snap to Grid, Show Minimap).
    func toggleCanvasOption(_ keyPath: WritableKeyPath<CanvasOptions, Bool>) {
        var options = canvasOptions
        options[keyPath: keyPath].toggle()
        optionsChanged(options)
    }

    // MARK: Auto-layout

    /// ⇧⌥L: lays out `slugs`, or the selection when two or more nodes are selected, else the whole Flow, as one
    /// undo entry. The canvas applies the new frames instantly (its `apply(flow:)` does not animate).
    func autoLayout(_ slugs: Set<Slug>?) {
        let targets = slugs ?? (selection.count >= 2 ? selection : nil)
        let positions = AutoLayout.positions(in: flow, targets: targets)
        guard !positions.isEmpty else { return }
        moveActions(positions, coalescing: false)
    }

    // MARK: Find

    /// Selects `slug` and asks the canvas to centre on it (find results).
    func select(andCenter slug: Slug) {
        setSelection([slug])
        centerRequest = CenterRequest(slug: slug, token: (centerRequest?.token ?? 0) + 1)
    }
}
