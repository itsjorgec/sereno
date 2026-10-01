// LayerTreeHitTesting — `hitTest(_:)` for the layer-tree renderer: ports before nodes before edges, answered
// from a spatial index over current geometry, never `CALayer.hitTest` (PRD §11.11 "< 1 ms"; ADR 0015).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    public extension LayerTreeRenderer {
        /// What is under `pointInView`: a port (24 pt target, never under 24–28 view pt — `CanvasPortHit`),
        /// else a node, else an edge (14 pt hit path), DESIGN §3–§4. Reads only model state; never causes
        /// layout or display.
        func hitTest(_ pointInView: CGPoint) -> CanvasHit {
            hitTest(canvasPoint: viewport.canvasPoint(from: pointInView))
        }

        /// `hitTest(_:)` for a point already in canvas coordinates, at the current zoom.
        func hitTest(canvasPoint point: CGPoint) -> CanvasHit {
            let index = currentHitIndex()
            let card = index.ids(containing: point).last { nodes[$0].frame.contains(point) }
            if let hit = portHit(at: point, index: index, card: card) {
                return hit
            }
            if let card {
                return .node(nodes[card].slug)
            }
            if let edge = edgeSet.edge(at: point) {
                return .edge(edgeSet.edges[edge].edge)
            }
            return .none
        }

        /// The topmost node whose card contains `point` (canvas), ignoring ports.
        func node(atCanvasPoint point: CGPoint) -> Slug? {
            let candidates = currentHitIndex().ids(containing: point)
            return candidates.reversed().first { nodes[$0].frame.contains(point) }.map { nodes[$0].slug }
        }

        /// Nodes intersecting `rect` (canvas), through the spatial index.
        func nodes(intersecting rect: CGRect) -> [CanvasNode] {
            currentHitIndex().ids(intersecting: rect).map { nodes[$0] }.filter { $0.frame.intersects(rect) }
        }
    }

    extension LayerTreeRenderer {
        /// The nearest port whose target contains `point` (canvas); on a tie the topmost node wins. The
        /// index grows node frames by only 12 pt, so candidates come from the target square, not the point.
        /// Over a card (`card`, the topmost node containing `point`) only that node's ports count, so a
        /// widened target never reaches into a neighbour's body.
        private func portHit(at point: CGPoint, index: CanvasSpatialIndex, card: Int?) -> CanvasHit? {
            let scale = viewport.scale
            let half = CanvasPortHit.halfSize(scale: scale)
            let square = CGRect(x: point.x - half, y: point.y - half, width: 2 * half, height: 2 * half)
            var best: (hit: CanvasHit, distance: CGFloat)?
            for position in index.ids(intersecting: square).reversed() where card == nil || card == position {
                let node = nodes[position]
                // The `error` port is live while revealed on hover or selection (DESIGN §3).
                let revealed = node.type.hasErrorPort
                    && (interaction[node.slug]?.hovered == true || selection.contains(node.slug))
                let errorPort = revealed ? Self.errorPortCenter(node.frame) : nil
                guard let found = CanvasPortHit.port(of: node, at: point, scale: scale, errorPort: errorPort),
                      found.distance < best?.distance ?? .infinity
                else { continue }
                switch found.port {
                case .input:
                    best = (.inputPort(node.slug), found.distance)
                case let .output(port):
                    best = (.outputPort(node.slug, port), found.distance)
                }
            }
            return best?.hit
        }

        static func errorPortCenter(_ frame: CGRect) -> CGPoint {
            CGPoint(x: frame.maxX - CanvasGeometry.errorPortInset, y: frame.maxY)
        }

        /// A port's centre in canvas points (the revealed `error` port included).
        func portCenter(_ slug: Slug, _ key: CanvasPortKey) -> CGPoint? {
            guard let node = currentNode(slug) else { return nil }
            switch key {
            case .input:
                return node.inputPort
            case let .output(port):
                if let center = node.outputPorts[port] {
                    return center
                }
                return port == .error && node.type.hasErrorPort ? Self.errorPortCenter(node.frame) : nil
            }
        }
    }
#endif
