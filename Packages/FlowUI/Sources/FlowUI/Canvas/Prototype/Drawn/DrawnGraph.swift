// DrawnGraph — the drawn renderer's mutable copy of a `CanvasScene` (ADR 0015 option B): current node frames and
// ports, cached edge paths (DESIGN §4: "cached per (from, to, positions), invalidated only when an endpoint node
// moves"), movable spatial indexes and hit-testing (PRD §11.11: < 1 ms).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Scene state that changes under the user's hand. Everything here is canvas points.
    @MainActor
    final class DrawnGraph {
        private(set) var nodes: [CanvasNode]
        private(set) var edges: [CanvasEdge]
        /// The 2 pt stroke paths, one per edge (DESIGN §4).
        private(set) var paths: [CGPath]
        /// The same curves cut into short pieces for drawing (`DrawnEdgeSegments`).
        private(set) var segments: [[DrawnEdgeSegment]]
        /// `true` for edges leaving an `error` port (DESIGN §4: error edge `danger`).
        let isErrorEdge: [Bool]
        private(set) var nodeIndex: DrawnSpatialIndex
        private(set) var edgeIndex: DrawnSpatialIndex
        /// Connected-port state per node (DESIGN §3).
        let ports: [DrawnPortState]
        /// The 14 pt hit outlines, built on first hit-test and dropped when the edge moves.
        private var hitPaths: [CGPath?]
        private let slugIndex: [Slug: Int]
        private let incidentEdges: [[Int]]

        init(scene: CanvasScene) {
            nodes = scene.nodes
            edges = scene.edges
            paths = scene.edges.map { $0.makePath() }
            segments = scene.edges.map(DrawnEdgeSegments.make)
            isErrorEdge = scene.edges.map { $0.edge.port == .error }
            hitPaths = Array(repeating: nil, count: scene.edges.count)
            slugIndex = scene.nodeIndex
            nodeIndex = DrawnSpatialIndex(base: scene.nodeSpatialIndex, rects: scene.nodes.map(\.frame))
            edgeIndex = DrawnSpatialIndex(base: scene.edgeSpatialIndex, rects: scene.edges.map(\.bounds))
            var incident = Array(repeating: [Int](), count: scene.nodes.count)
            var ports = Array(repeating: DrawnPortState(), count: scene.nodes.count)
            for (id, edge) in scene.edges.enumerated() {
                if let from = scene.nodeIndex[edge.edge.from] {
                    incident[from].append(id)
                    ports[from].connectedOutputs.insert(edge.edge.port)
                }
                if let to = scene.nodeIndex[edge.edge.to], edge.edge.to != edge.edge.from {
                    incident[to].append(id)
                    ports[to].inputConnected = true
                }
            }
            incidentEdges = incident
            self.ports = ports
        }

        func index(of slug: Slug) -> Int? {
            slugIndex[slug]
        }

        /// The canvas rect a move of this node dirties: its painted bounds and those of its edges.
        func dirtyBounds(ofNode id: Int) -> CGRect {
            incidentEdges[id].reduce(DrawnMetrics.visualBounds(of: nodes[id].frame)) { $0.union(edges[$1].bounds) }
        }

        /// Moves node `id` so its frame's top-left is `origin`; rebuilds only its incident edge paths. Returns
        /// the union of the old and new painted bounds of the node and those edges.
        func move(_ id: Int, to origin: CGPoint) -> CGRect {
            let before = dirtyBounds(ofNode: id)
            let dx = origin.x - nodes[id].frame.minX
            let dy = origin.y - nodes[id].frame.minY
            guard dx != 0 || dy != 0 else { return .null }
            var node = nodes[id]
            node.frame.origin = origin
            node.inputPort = node.inputPort.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            node.outputPorts = node.outputPorts.mapValues { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            nodes[id] = node
            nodeIndex.update(id, rect: node.frame)
            for edgeID in incidentEdges[id] {
                let edge = edges[edgeID].edge
                guard let from = slugIndex[edge.from], let to = slugIndex[edge.to],
                      let start = nodes[from].outputPorts[edge.port], let end = nodes[to].inputPort
                else { continue }
                let moved = CanvasEdge(edge: edge, start: start, end: end)
                edges[edgeID] = moved
                paths[edgeID] = moved.makePath()
                segments[edgeID] = DrawnEdgeSegments.make(moved)
                hitPaths[edgeID] = nil
                edgeIndex.update(edgeID, rect: moved.bounds)
            }
            return before.union(dirtyBounds(ofNode: id))
        }

        // MARK: Hit-testing (DESIGN §3–§4: ports, then nodes, then edges)

        func hit(at point: CGPoint) -> CanvasHit {
            let slop = CanvasGeometry.portHitSize / 2
            let near = nodeIndex.ids(intersecting: CGRect(
                x: point.x - slop, y: point.y - slop, width: slop * 2, height: slop * 2
            )).reversed()
            for id in near {
                if let hit = portHit(id, at: point, slop: slop) {
                    return hit
                }
            }
            for id in near where nodes[id].frame.contains(point) {
                return .node(nodes[id].slug)
            }
            for id in edgeIndex.ids(containing: point) where hitPath(id).contains(point) {
                return .edge(edges[id].edge)
            }
            return .none
        }

        private func portHit(_ id: Int, at point: CGPoint, slop: CGFloat) -> CanvasHit? {
            let node = nodes[id]
            func within(_ center: CGPoint) -> Bool {
                abs(center.x - point.x) <= slop && abs(center.y - point.y) <= slop
            }
            if let input = node.inputPort, within(input) {
                return .inputPort(node.slug)
            }
            for (port, center) in node.outputPorts where within(center) {
                return .outputPort(node.slug, port)
            }
            return nil
        }

        private func hitPath(_ id: Int) -> CGPath {
            if let path = hitPaths[id] {
                return path
            }
            let path = paths[id].copy(
                strokingWithWidth: CanvasGeometry.edgeHitWidth, lineCap: .round, lineJoin: .round, miterLimit: 0
            )
            hitPaths[id] = path
            return path
        }
    }
#endif
