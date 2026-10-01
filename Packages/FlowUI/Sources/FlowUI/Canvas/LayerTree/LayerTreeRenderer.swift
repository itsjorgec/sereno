// LayerTreeRenderer — ADR 0015 option A: one `CALayer` per node, `CAShapeLayer` edges, pan/zoom by
// transforming a container layer (PRD §11.11, task 2.5). Helpers live in `Prototype/LayerTree/`.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Draws a `CanvasScene` as a Core Animation layer tree (ADR 0015 option A, PRD §11.11):
    ///
    /// - `canvasLayer` holds everything in canvas points; pan/zoom sets its transform to the viewport's and
    ///   nothing else is laid out or redrawn (DESIGN §5 performance note).
    /// - One `NodeLayer` per node (DESIGN §3), above one `EdgeLayerSet` (DESIGN §4), above the `grid.dot`
    ///   pattern (DESIGN §2.2).
    /// - Text is re-rasterised at screen scale × zoom once a zoom settles (`LayerTreeOptions.rescaleDelay`);
    ///   during the gesture the compositor scales the previous bitmaps.
    /// - Moving a node moves its layer and re-paths only its incident edges (PRD §11.11 "only dirty nodes
    ///   redraw"); selection restyles only nodes whose state changed.
    ///
    /// Implicit animations are disabled on every mutation so the harness measures the real work.
    @MainActor
    public final class LayerTreeRenderer: CanvasRenderer {
        public static let identifier = "layers"
        public static let displayName = "CALayer per node"

        /// Flags every new renderer is built with; the defaults are what task 2.5 measured best.
        static var defaultOptions = LayerTreeOptions()

        public let view: UIView
        public let scene: CanvasScene
        public var viewport: CanvasViewport = .identity {
            didSet { applyViewport(previous: oldValue) }
        }

        let options: LayerTreeOptions
        /// Transformed container: canvas points in, view points out.
        let canvasLayer = CALayer()
        let edgeSet: EdgeLayerSet
        private(set) var nodeLayers: [NodeLayer] = []
        /// Current node geometry (frames and port centres follow `moveNode`).
        private(set) var nodes: [CanvasNode]
        private var hitIndex: CanvasSpatialIndex
        private var hitIndexIsStale = false
        /// Edge indexes touching each node, by node index.
        private let incidentEdges: [[Int]]
        private var selection: Set<Slug> = []
        private(set) var style: LayerTreeStyle
        private var gridLayer: CALayer?
        private var textScale: CGFloat = 0
        private var rescaleTask: Task<Void, Never>?

        public convenience init(scene: CanvasScene) {
            self.init(scene: scene, options: Self.defaultOptions)
        }

        init(scene: CanvasScene, options: LayerTreeOptions) {
            self.scene = scene
            self.options = options
            nodes = scene.nodes
            let canvasView = LayerTreeCanvasView()
            view = canvasView
            view.backgroundColor = CanvasPalette.surfaceSunken
            view.clipsToBounds = true
            style = LayerTreeStyle(traits: view.traitCollection)
            hitIndex = Self.makeHitIndex(scene.nodes)
            incidentEdges = Self.incidentEdges(in: scene)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeSet = EdgeLayerSet(
                edges: scene.edges, index: scene.edgeSpatialIndex, mode: options.edgeMode, style: style
            )
            canvasLayer.anchorPoint = .zero
            canvasLayer.frame = .zero
            if options.grid {
                let grid = LayerTreeGrid.makeLayer(covering: scene.bounds, style: style)
                canvasLayer.addSublayer(grid)
                gridLayer = grid
            }
            canvasLayer.addSublayer(edgeSet.group)
            buildNodes()
            view.layer.addSublayer(canvasLayer)
            applyTextScale(force: true)
            CATransaction.commit()
            canvasView.renderer = self
            let traits: [UITrait] = [UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]
            view.registerForTraitChanges(traits) { [weak self] (_: UIView, previous: UITraitCollection) in
                self?.traitsChanged(previous: previous)
            }
        }

        private func buildNodes() {
            var connected = Array(repeating: Set<PortKey>(), count: scene.nodes.count)
            for edge in scene.edges {
                if let from = scene.nodeIndex[edge.edge.from] {
                    connected[from].insert(.output(edge.edge.port))
                }
                if let to = scene.nodeIndex[edge.edge.to] {
                    connected[to].insert(.input)
                }
            }
            nodeLayers = scene.nodes.enumerated().map { position, node in
                let layer = NodeLayer(
                    node: node, index: position, connected: connected[position], style: style, options: options
                )
                layer.shouldRasterize = options.rasterizeNodes
                canvasLayer.addSublayer(layer)
                return layer
            }
        }

        // MARK: CanvasRenderer

        public func setSelection(_ newSelection: Set<Slug>) {
            let changed = selection.symmetricDifference(newSelection)
            selection = newSelection
            guard !changed.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for slug in changed {
                if let position = scene.nodeIndex[slug] {
                    nodeLayers[position].setSelected(newSelection.contains(slug), style: style)
                }
            }
            CATransaction.commit()
        }

        public func moveNode(_ slug: Slug, to origin: CGPoint) {
            guard let position = scene.nodeIndex[slug] else { return }
            let old = nodes[position].frame.origin
            let dx = origin.x - old.x
            let dy = origin.y - old.y
            guard dx != 0 || dy != 0 else { return }
            nodes[position].frame.origin = origin
            nodes[position].inputPort = nodes[position].inputPort.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            nodes[position].outputPorts = nodes[position].outputPorts.mapValues { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            nodeLayers[position].frame = nodes[position].frame
            edgeSet.update(incidentEdges[position].compactMap(currentGeometry(ofEdge:)))
            CATransaction.commit()
            hitIndexIsStale = true
        }

        public func nodeFrame(_ slug: Slug) -> CGRect? {
            scene.nodeIndex[slug].map { nodes[$0].frame }
        }

        // MARK: Geometry

        /// The edge's endpoints recomputed from the current node geometry.
        private func currentGeometry(ofEdge position: Int) -> (index: Int, edge: CanvasEdge)? {
            let edge = scene.edges[position].edge
            guard let from = scene.nodeIndex[edge.from], let to = scene.nodeIndex[edge.to],
                  let start = nodes[from].outputPorts[edge.port], let end = nodes[to].inputPort
            else { return nil }
            return (position, CanvasEdge(edge: edge, start: start, end: end))
        }

        /// The node index hit-testing uses: frames grown by half the 24 pt port target so ports hanging off
        /// the top and bottom edges are found too (DESIGN §3).
        func currentHitIndex() -> CanvasSpatialIndex {
            if hitIndexIsStale {
                hitIndex = Self.makeHitIndex(nodes)
                hitIndexIsStale = false
            }
            return hitIndex
        }

        private static func makeHitIndex(_ nodes: [CanvasNode]) -> CanvasSpatialIndex {
            let grow = -CanvasGeometry.portHitSize / 2
            return CanvasSpatialIndex(
                items: nodes.enumerated().map { .init(id: $0, rect: $1.frame.insetBy(dx: grow, dy: grow)) }
            )
        }

        private static func incidentEdges(in scene: CanvasScene) -> [[Int]] {
            var incident = Array(repeating: [Int](), count: scene.nodes.count)
            for (position, edge) in scene.edges.enumerated() {
                if let from = scene.nodeIndex[edge.edge.from] {
                    incident[from].append(position)
                }
                if let to = scene.nodeIndex[edge.edge.to], edge.edge.to != edge.edge.from {
                    incident[to].append(position)
                }
            }
            return incident
        }

        // MARK: Viewport

        private func applyViewport(previous: CanvasViewport) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvasLayer.setAffineTransform(viewport.transform)
            CATransaction.commit()
            if viewport.scale != previous.scale {
                scheduleRescale()
            }
        }

        /// Re-rasterises text once the zoom has been still for `rescaleDelay` (not per frame), visible nodes
        /// first, `rescaleChunk` nodes per frame so the pass never blocks the main thread for a whole frame.
        private func scheduleRescale() {
            guard options.rescaleTextOnZoomEnd || options.rasterizeNodes else { return }
            rescaleTask?.cancel()
            let delay = options.rescaleDelay
            rescaleTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.rescaleProgressively()
            }
        }

        private func rescaleProgressively() async {
            let target = targetTextScale
            textScale = target
            let visible = Set(currentHitIndex().ids(intersecting: viewport.visibleCanvasRect(in: view.bounds)))
            let pending = (visible.sorted() + nodeLayers.indices.filter { !visible.contains($0) })
                .filter { nodeLayers[$0].textScale != target }
            var cursor = 0
            while cursor < pending.count, !Task.isCancelled {
                let chunk = pending[cursor ..< min(cursor + options.rescaleChunk, pending.count)]
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for position in chunk {
                    setScale(target, on: nodeLayers[position])
                }
                CATransaction.commit()
                cursor += chunk.count
                try? await Task.sleep(for: .milliseconds(8))
            }
        }

        private func setScale(_ scale: CGFloat, on layer: NodeLayer) {
            layer.setTextScale(scale)
            if options.rasterizeNodes {
                layer.rasterizationScale = scale
            }
        }

        var screenScale: CGFloat {
            let scale = view.traitCollection.displayScale
            return scale > 0 ? scale : 2
        }

        /// Backing scale for text and rasterised nodes at the current zoom.
        var targetTextScale: CGFloat {
            let zoom = options.rescaleTextOnZoomEnd || options.rasterizeNodes ? viewport.scale : 1
            let raw = screenScale * min(zoom, CanvasGeometry.zoomMax)
            return max((raw * 4).rounded(.up) / 4, options.minimumTextScale)
        }

        /// Sets text `contentsScale` (and `rasterizationScale`) on every node at once — first paint and display
        /// changes only; zooms go through `rescaleProgressively()`. Returns whether anything changed.
        @discardableResult
        func applyTextScale(force: Bool) -> Bool {
            let target = targetTextScale
            guard force || target != textScale else { return false }
            textScale = target
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in nodeLayers {
                setScale(target, on: layer)
            }
            CATransaction.commit()
            return true
        }

        // MARK: Appearance

        private func traitsChanged(previous: UITraitCollection) {
            let traits = view.traitCollection
            if traits.userInterfaceStyle != previous.userInterfaceStyle {
                style = LayerTreeStyle(traits: traits)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for layer in nodeLayers {
                    layer.apply(style: style)
                }
                edgeSet.apply(style: style)
                if let gridLayer {
                    LayerTreeGrid.apply(style: style, to: gridLayer)
                }
                CATransaction.commit()
            }
            if traits.displayScale != previous.displayScale {
                applyTextScale(force: true)
            }
        }

        /// Every layer the renderer owns, for the memory note in the ADR 0015 report.
        var layerCount: Int {
            2 + (gridLayer == nil ? 0 : 1) + edgeSet.layerCount + nodeLayers.reduce(0) { $0 + $1.layerCount }
        }
    }
#endif
