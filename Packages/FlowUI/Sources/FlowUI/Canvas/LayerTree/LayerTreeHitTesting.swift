// LayerTreeHitTesting — `hitTest(_:)` for the layer-tree renderer: ports before nodes before edges, answered
// from a spatial index over current geometry, never `CALayer.hitTest` (PRD §11.11 "< 1 ms"; ADR 0015).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    public extension LayerTreeRenderer {
        /// What is under `pointInView`: a port (24 pt target), else a node, else an edge (14 pt hit path),
        /// DESIGN §3–§4. Reads only model state; never causes layout or display.
        func hitTest(_ pointInView: CGPoint) -> CanvasHit {
            hitTest(canvasPoint: viewport.canvasPoint(from: pointInView))
        }

        /// `hitTest(_:)` for a point already in canvas coordinates.
        func hitTest(canvasPoint point: CGPoint) -> CanvasHit {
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
            // The `error` port is live while revealed on hover or selection (DESIGN §3).
            if node.type.hasErrorPort, node.outputPorts[.error] == nil,
               interaction[node.slug]?.hovered == true || selection.contains(node.slug),
               within(Self.errorPortCenter(node.frame))
            {
                return .outputPort(node.slug, .error)
            }
            return nil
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
