// LayerTreeHitTesting — `hitTest(_:)` for the layer-tree renderer: ports before nodes before edges, answered
// from a spatial index (default) or from `CALayer.hitTest(_:)` (PRD §11.11 "hit-testing < 1 ms"; task 2.5).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    public extension LayerTreeRenderer {
        /// What is under `pointInView`: a port (24 pt target), else a node, else an edge (14 pt hit path),
        /// DESIGN §3–§4. Reads only model state; never causes layout or display.
        func hitTest(_ pointInView: CGPoint) -> CanvasHit {
            switch options.hitTestMode {
            case .spatialIndex: indexHitTest(pointInView)
            case .layerTree: layerTreeHitTest(pointInView)
            }
        }
    }

    extension LayerTreeRenderer {
        /// `CanvasSpatialIndex` over the current node frames, then exact geometry; edges through the edge
        /// index and the cached stroked hit path.
        func indexHitTest(_ pointInView: CGPoint) -> CanvasHit {
            let point = viewport.canvasPoint(from: pointInView)
            let candidates = currentHitIndex().ids(containing: point)
            for position in candidates.reversed() {
                if let hit = portHit(nodes[position], at: point) {
                    return hit
                }
            }
            for position in candidates.reversed() where nodes[position].frame.contains(point) {
                return .node(nodes[position].slug)
            }
            if let edge = edgeSet.edge(at: point) {
                return .edge(edgeSet.edges[edge].edge)
            }
            return .none
        }

        private func portHit(_ node: CanvasNode, at point: CGPoint) -> CanvasHit? {
            let half = CanvasGeometry.portHitSize / 2
            func within(_ center: CGPoint) -> Bool {
                abs(center.x - point.x) <= half && abs(center.y - point.y) <= half
            }
            if let input = node.inputPort, within(input) {
                return .inputPort(node.slug)
            }
            for (port, center) in node.outputPorts where within(center) {
                return .outputPort(node.slug, port)
            }
            return nil
        }

        /// `CALayer.hitTest(_:)` from the canvas container down, then up the superlayer chain to the first
        /// port, node or edge layer. A merged edge layer cannot say which edge was hit, so edges fall back to
        /// the index in that mode.
        func layerTreeHitTest(_ pointInView: CGPoint) -> CanvasHit {
            var layer = canvasLayer.hitTest(pointInView)
            while let current = layer, current !== canvasLayer {
                if let hit = hit(for: current) {
                    return hit
                }
                layer = current.superlayer
            }
            if edgeSet.mode == .merged, let edge = edgeSet.edge(at: viewport.canvasPoint(from: pointInView)) {
                return .edge(edgeSet.edges[edge].edge)
            }
            return .none
        }

        private func hit(for layer: CALayer) -> CanvasHit? {
            if let port = layer as? PortLayer, let node = port.superlayer as? NodeLayer {
                let slug = nodes[node.nodeIndex].slug
                return port.port.map { .outputPort(slug, $0) } ?? .inputPort(slug)
            }
            if let node = layer as? NodeLayer {
                return .node(nodes[node.nodeIndex].slug)
            }
            if let edge = layer as? EdgeShapeLayer {
                return .edge(edgeSet.edges[edge.edgeIndex].edge)
            }
            return nil
        }
    }
#endif
