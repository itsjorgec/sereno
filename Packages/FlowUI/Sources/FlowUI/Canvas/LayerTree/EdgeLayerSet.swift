// EdgeLayerSet — the canvas edges as Core Animation shape layers, with cached paths and dirty-edge rebuilds
// (DESIGN §4, PRD §11.11; ADR 0015 option A, task 2.5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Owns every edge's current geometry, its cached bezier path, its lazily built 14 pt hit path, a spatial
    /// index over current edge bounds, and the layers that draw them — either one `CAShapeLayer` per edge or
    /// one merged `CAShapeLayer` (`LayerTreeOptions.EdgeMode`). Edge paths are rebuilt only for edges whose
    /// endpoint node moved (DESIGN §4: "cached per (from, to, positions) and invalidated only when an endpoint
    /// node moves").
    @MainActor
    final class EdgeLayerSet {
        /// Parent of every edge layer; sits under the node layers.
        let group = CALayer()
        let mode: LayerTreeOptions.EdgeMode
        private(set) var edges: [CanvasEdge]
        private var paths: [CGPath]
        private var hitPaths: [CGPath?]
        private var layers: [EdgeShapeLayer] = []
        private var merged: CAShapeLayer?
        private var index: CanvasSpatialIndex
        private var indexIsStale = false

        init(edges: [CanvasEdge], index: CanvasSpatialIndex, mode: LayerTreeOptions.EdgeMode, style: LayerTreeStyle) {
            self.edges = edges
            self.index = index
            self.mode = mode
            paths = edges.map { $0.makePath() }
            hitPaths = Array(repeating: nil, count: edges.count)
            switch mode {
            case .perEdge:
                layers = edges.indices.map { position in
                    let layer = EdgeShapeLayer(edgeIndex: position, owner: self)
                    layer.lineWidth = CanvasGeometry.edgeWidth
                    layer.fillColor = nil
                    layer.lineCap = .round
                    return layer
                }
                for position in edges.indices {
                    place(position)
                    group.addSublayer(layers[position])
                }
            case .merged:
                let layer = CAShapeLayer()
                layer.lineWidth = CanvasGeometry.edgeWidth
                layer.fillColor = nil
                layer.lineCap = .round
                group.addSublayer(layer)
                merged = layer
                rebuildMerged()
            }
            apply(style: style)
        }

        var layerCount: Int {
            1 + (group.sublayers?.count ?? 0)
        }

        /// 2 pt `edge` stroke (DESIGN §4).
        func apply(style: LayerTreeStyle) {
            merged?.strokeColor = style.edge
            for layer in layers {
                layer.strokeColor = style.edge
            }
        }

        /// Replaces the geometry of the given edges (their endpoint node moved) and re-paths only those.
        func update(_ changed: [(index: Int, edge: CanvasEdge)]) {
            guard !changed.isEmpty else { return }
            for (position, edge) in changed {
                edges[position] = edge
                paths[position] = edge.makePath()
                hitPaths[position] = nil
                if mode == .perEdge {
                    place(position)
                }
            }
            if mode == .merged {
                rebuildMerged()
            }
            indexIsStale = true
        }

        /// The topmost edge whose 14 pt hit path contains `point` (canvas points, DESIGN §4).
        func edge(at point: CGPoint) -> Int? {
            if indexIsStale {
                index = CanvasSpatialIndex(items: edges.enumerated().map { .init(id: $0, rect: $1.bounds) })
                indexIsStale = false
            }
            for candidate in index.ids(containing: point).reversed() where hitPathContains(candidate, point) {
                return candidate
            }
            return nil
        }

        /// Whether edge `position`'s hit path contains `point` (canvas points). The stroked hit path is built on
        /// first use and cached until the edge moves.
        func hitPathContains(_ position: Int, _ point: CGPoint) -> Bool {
            let hitPath: CGPath
            if let cached = hitPaths[position] {
                hitPath = cached
            } else {
                hitPath = paths[position].copy(
                    strokingWithWidth: CanvasGeometry.edgeHitWidth,
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 0
                )
                hitPaths[position] = hitPath
            }
            return hitPath.contains(point)
        }

        /// One layer per edge: the layer's frame is the edge's bounds so Core Animation can cull it, and its
        /// path is the cached canvas path shifted into the layer.
        private func place(_ position: Int) {
            let layer = layers[position]
            let bounds = edges[position].bounds
            var shift = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
            layer.frame = bounds
            layer.path = paths[position].copy(using: &shift)
        }

        private func rebuildMerged() {
            let path = CGMutablePath()
            for edgePath in paths {
                path.addPath(edgePath)
            }
            merged?.path = path
        }
    }

    /// One edge's `CAShapeLayer`. `contains(_:)` tests the 14 pt hit path so the `CALayer.hitTest(_:)` variant
    /// can find edges (a shape layer's default `contains` is its bounding box).
    final class EdgeShapeLayer: CAShapeLayer {
        private(set) var edgeIndex = -1
        private weak var owner: EdgeLayerSet?

        @MainActor
        init(edgeIndex: Int, owner: EdgeLayerSet) {
            super.init()
            self.edgeIndex = edgeIndex
            self.owner = owner
        }

        override init(layer: Any) {
            super.init(layer: layer)
            if let other = layer as? EdgeShapeLayer {
                edgeIndex = other.edgeIndex
            }
        }

        required init?(coder _: NSCoder) {
            nil
        }

        override func contains(_ point: CGPoint) -> Bool {
            let canvasPoint = CGPoint(x: point.x + frame.minX, y: point.y + frame.minY)
            let position = edgeIndex
            guard let owner else { return false }
            return MainActor.assumeIsolated {
                owner.hitPathContains(position, canvasPoint)
            }
        }
    }
#endif
