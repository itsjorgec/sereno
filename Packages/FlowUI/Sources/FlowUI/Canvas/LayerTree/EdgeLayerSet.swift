// EdgeLayerSet — the canvas edges as one `CAShapeLayer` each, with cached paths, dirty-edge rebuilds,
// identity-keyed diffing and the edge styles of DESIGN §4 / D-23 (ADR 0015 option A).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// How one edge is drawn right now, beyond its run style.
    struct EdgeHighlight: OptionSet, Hashable {
        let rawValue: Int
        /// Hovered: `accent` (DESIGN §4).
        static let hovered = EdgeHighlight(rawValue: 1)
        /// The splice target of a node drag: `accent`, 4 pt (DESIGN §5; node.css `is-splice-target`).
        static let spliceTarget = EdgeHighlight(rawValue: 2)
        /// The selected edge: `accent`, 3 pt so it stays distinguishable from a merely hovered one (task 6.14e).
        static let selected = EdgeHighlight(rawValue: 4)
    }

    /// Owns every edge's current geometry, its cached bezier path, its lazily built 14 pt hit path, a spatial
    /// index over current edge bounds, and one `CAShapeLayer` per edge framed to its bounds (compositor
    /// culling). Paths are rebuilt only for edges whose endpoint node moved (DESIGN §4).
    @MainActor
    final class EdgeLayerSet {
        /// Parent of every edge layer; sits under the node layers.
        let group = CALayer()
        private(set) var edges: [CanvasEdge]
        private var paths: [CGPath]
        private var hitPaths: [CGPath?]
        private var layers: [CAShapeLayer]
        private(set) var positions: [Edge: Int] = [:]
        private var index: CanvasSpatialIndex
        private var indexIsStale = false
        private var runStyles: [Edge: CanvasEdgeRunStyle] = [:]
        private var highlights: [Edge: EdgeHighlight] = [:]
        private var style: LayerTreeStyle

        init(edges: [CanvasEdge], style: LayerTreeStyle) {
            self.edges = edges
            self.style = style
            paths = edges.map { $0.makePath() }
            hitPaths = Array(repeating: nil, count: edges.count)
            layers = []
            index = CanvasSpatialIndex(items: [])
            layers = edges.indices.map { _ in Self.makeLayer() }
            for position in edges.indices {
                place(position)
                layers[position].strokeColor = style.edge
                group.addSublayer(layers[position])
            }
            reindex()
        }

        var layerCount: Int {
            1 + layers.count
        }

        private static func makeLayer() -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.lineWidth = CanvasGeometry.edgeWidth
            layer.fillColor = nil
            layer.lineCap = .round
            return layer
        }

        func edge(_ edge: Edge) -> CanvasEdge? {
            positions[edge].map { edges[$0] }
        }

        // MARK: Diff

        /// Moves the set to `newEdges` (the new scene's order), reusing the layer of every surviving edge,
        /// re-pathing only `rerouted` ones, adding and removing the rest (ADR 0027 §4).
        func apply(_ newEdges: [CanvasEdge], rerouted: Set<Edge>) {
            var oldLayers: [Edge: CAShapeLayer] = [:]
            var oldPaths: [Edge: CGPath] = [:]
            var oldHitPaths: [Edge: CGPath] = [:]
            for (position, edge) in edges.enumerated() {
                oldLayers[edge.edge] = layers[position]
                oldPaths[edge.edge] = paths[position]
                oldHitPaths[edge.edge] = hitPaths[position]
            }
            edges = newEdges
            paths = []
            hitPaths = []
            layers = []
            paths.reserveCapacity(newEdges.count)
            var created: [Edge] = []
            for edge in newEdges {
                let reused = oldLayers.removeValue(forKey: edge.edge)
                let layer = reused ?? Self.makeLayer()
                if reused == nil {
                    group.addSublayer(layer)
                    created.append(edge.edge)
                }
                layers.append(layer)
                if reused != nil, !rerouted.contains(edge.edge), let path = oldPaths[edge.edge] {
                    paths.append(path)
                    hitPaths.append(oldHitPaths[edge.edge])
                } else {
                    paths.append(edge.makePath())
                    hitPaths.append(nil)
                    place(layers.count - 1)
                }
            }
            for layer in oldLayers.values {
                layer.removeFromSuperlayer()
            }
            let alive = Set(newEdges.map(\.edge))
            runStyles = runStyles.filter { alive.contains($0.key) }
            highlights = highlights.filter { alive.contains($0.key) }
            reindex()
            for edge in created {
                restyle(edge)
            }
        }

        private func reindex() {
            positions = Dictionary(edges.enumerated().map { ($1.edge, $0) }, uniquingKeysWith: { first, _ in first })
            indexIsStale = true
        }

        /// Replaces the geometry of the given edges (their endpoint node moved) and re-paths only those.
        func update(_ changed: [CanvasEdge]) {
            guard !changed.isEmpty else { return }
            for edge in changed {
                guard let position = positions[edge.edge] else { continue }
                edges[position] = edge
                paths[position] = edge.makePath()
                hitPaths[position] = nil
                place(position)
            }
            indexIsStale = true
        }

        // MARK: Hit testing

        /// The current canvas bounds of `edge` (its accessibility frame).
        func bounds(of edge: Edge) -> CGRect? {
            positions[edge].map { edges[$0].bounds }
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

        // MARK: Style

        /// 2 pt `edge` stroke by default (DESIGN §4); run styles and highlights on top.
        func apply(style: LayerTreeStyle) {
            self.style = style
            for edge in edges {
                restyle(edge.edge)
            }
        }

        /// Replaces every run style (`nil` restores the default look, D-23).
        func setRunStyles(_ styles: [Edge: CanvasEdgeRunStyle]) {
            let touched = Set(runStyles.keys).union(styles.keys)
            runStyles = styles.filter { $0.value != .normal }
            for edge in touched {
                restyle(edge)
            }
        }

        func setHighlight(_ highlight: EdgeHighlight, on edge: Edge?, exclusive: Bool = true) {
            var touched: Set<Edge> = []
            if exclusive {
                for (key, value) in highlights where value.contains(highlight) && key != edge {
                    highlights[key] = value.subtracting(highlight)
                    touched.insert(key)
                }
            }
            if let edge, positions[edge] != nil, !(highlights[edge]?.contains(highlight) ?? false) {
                highlights[edge, default: []].insert(highlight)
                touched.insert(edge)
            }
            for edge in touched {
                if highlights[edge]?.isEmpty ?? false {
                    highlights[edge] = nil
                }
                restyle(edge)
            }
        }

        private func restyle(_ edge: Edge) {
            guard let position = positions[edge] else { return }
            let layer = layers[position]
            let run = runStyles[edge] ?? .normal
            let highlight = highlights[edge] ?? []
            var color = style.edgeColor(run.color)
            if !highlight.isEmpty {
                color = style.accent
            }
            layer.strokeColor = color
            layer.lineWidth = if highlight.contains(.spliceTarget) {
                4
            } else if highlight.contains(.selected) {
                CanvasGeometry.selectedEdgeWidth
            } else {
                CanvasGeometry.edgeWidth
            }
            layer.lineDashPattern = run.dashPattern?.map { NSNumber(value: $0) }
            if run.animatesDash, !UIAccessibility.isReduceMotionEnabled {
                if layer.animation(forKey: "dash") == nil {
                    let animation = CABasicAnimation(keyPath: "lineDashPhase")
                    animation.fromValue = 0
                    animation.toValue = -CanvasRunStyle.liveDashPattern.reduce(0, +)
                    animation.duration = CanvasRunStyle.liveDashPeriod
                    animation.repeatCount = .infinity
                    layer.add(animation, forKey: "dash")
                }
            } else {
                layer.removeAnimation(forKey: "dash")
            }
        }
    }
#endif
