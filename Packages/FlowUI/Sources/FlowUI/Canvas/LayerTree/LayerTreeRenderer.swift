// LayerTreeRenderer — the canvas renderer (ADR 0015 option A): one `CALayer` per node, one `CAShapeLayer` per
// edge, pan/zoom by transforming a container layer (PRD §11.11). Helpers live in `LayerTree/`; states, run
// styling and level-of-detail in `LayerTreeRenderer+States.swift`.

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// Draws a `CanvasScene` as a Core Animation layer tree (ADR 0015, PRD §11.11):
    ///
    /// - `canvasLayer` holds everything in canvas points; pan/zoom sets its transform to the viewport's and
    ///   nothing else is laid out or redrawn (DESIGN §5 performance note).
    /// - One `NodeLayer` per node (DESIGN §3), above one `EdgeLayerSet` (DESIGN §4), above the `grid.dot`
    ///   pattern (DESIGN §2.2).
    /// - `apply(scene:)` diffs by slug and edge identity (`CanvasSceneDiff`) and touches only changed layers
    ///   (ADR 0027 §4).
    /// - Text is re-rasterised at screen scale × zoom once a zoom settles; below `levelOfDetailZoom` no text
    ///   is drawn at all (ADR 0015 binding follow-up).
    ///
    /// Implicit animations are disabled on every mutation; the only animations are DESIGN §2.3's.
    @MainActor
    public final class LayerTreeRenderer: CanvasRenderer {
        public static let identifier = "layers"
        public static let displayName = "CALayer per node"

        /// Flags every new renderer is built with.
        static var defaultOptions = LayerTreeOptions()

        public let view: UIView
        public private(set) var scene: CanvasScene
        public var viewport: CanvasViewport = .identity {
            didSet { applyViewport(previous: oldValue) }
        }

        var options: LayerTreeOptions
        /// Transformed container: canvas points in, view points out.
        let canvasLayer = CALayer()
        private(set) var edgeSet: EdgeLayerSet
        private(set) var nodeLayers: [NodeLayer] = []
        /// Current node geometry (frames and port centres follow `moveNode`), in `scene.nodes` order.
        private(set) var nodes: [CanvasNode]
        private(set) var nodePositions: [Slug: Int]
        private var hitIndex: CanvasSpatialIndex
        private var hitIndexIsStale = false
        /// Edges touching each node.
        private var incidentEdges: [Slug: [Edge]]
        var selection: Set<Slug> = []
        /// The selected edge, drawn `accent` 3 pt (task 6.14e); VoiceOver gets an element for it.
        var selectedEdge: Edge?
        var interaction: [Slug: NodeInteraction] = [:]
        var emphasizedPorts: [Slug: [CanvasPortKey: PortEmphasis]] = [:]
        var runOverlay: CanvasRunOverlay?
        private(set) var style: LayerTreeStyle
        private var gridLayer: CALayer?
        var textScale: CGFloat = 0
        var rescaleTask: Task<Void, Never>?
        /// The level-of-detail state the nodes are moving to (ADR 0015).
        var detailTarget = true
        var detailTask: Task<Void, Never>?
        /// Whether nodes got their first level-of-detail state (at the first viewport or layout).
        var detailInitialized = false

        public convenience init(scene: CanvasScene) {
            self.init(scene: scene, options: Self.defaultOptions)
        }

        init(scene: CanvasScene, options: LayerTreeOptions) {
            self.scene = scene
            self.options = options
            nodes = scene.nodes
            nodePositions = scene.nodeIndex
            let canvasView = LayerTreeCanvasView()
            view = canvasView
            view.backgroundColor = CanvasPalette.surfaceSunken
            view.clipsToBounds = true
            style = LayerTreeStyle(traits: view.traitCollection)
            hitIndex = Self.makeHitIndex(scene.nodes)
            incidentEdges = Self.incidentEdges(scene.edges)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeSet = EdgeLayerSet(edges: scene.edges, style: style)
            canvasLayer.anchorPoint = .zero
            canvasLayer.frame = .zero
            if options.grid {
                let grid = LayerTreeGrid.makeLayer(covering: scene.bounds, style: style)
                canvasLayer.addSublayer(grid)
                gridLayer = grid
            }
            canvasLayer.addSublayer(edgeSet.group)
            nodeLayers = scene.nodes.enumerated().map { makeNodeLayer($1, index: $0, connected: nil) }
            view.layer.addSublayer(canvasLayer)
            applyTextScale(force: true)
            CATransaction.commit()
            canvasView.renderer = self
            let traits: [UITrait] = [UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]
            view.registerForTraitChanges(traits) { [weak self] (_: UIView, previous: UITraitCollection) in
                self?.traitsChanged(previous: previous)
            }
        }

        private lazy var connectedCache = CanvasSceneDiff.connectedPorts(scene.edges.map(\.edge))

        func makeNodeLayer(_ node: CanvasNode, index: Int, connected: [Slug: Set<CanvasPortKey>]?) -> NodeLayer {
            let ports = (connected ?? connectedCache)[node.slug] ?? []
            let layer = NodeLayer(node: node, connected: ports, style: style, options: options)
            layer.nodeIndex = index
            if textScale > 0 {
                layer.setTextScale(textScale)
            }
            if detailInitialized {
                layer.setDetailed(detailTarget)
            }
            if interaction[node.slug] != nil || selection.contains(node.slug) || runOverlay != nil {
                layer.setState(visualState(for: node.slug), style: style)
            }
            canvasLayer.addSublayer(layer)
            return layer
        }

        // MARK: CanvasRenderer

        public func setSelection(_ newSelection: Set<Slug>) {
            let changed = selection.symmetricDifference(newSelection)
            selection = newSelection
            guard !changed.isEmpty else { return }
            refreshStates(changed)
        }

        public func moveNode(_ slug: Slug, to origin: CGPoint) {
            moveNodes([slug: origin])
        }

        /// Moves several nodes at once; each incident edge is re-pathed once (PRD §11.11 "only dirty nodes
        /// redraw").
        public func moveNodes(_ origins: [Slug: CGPoint]) {
            var dirtyEdges: Set<Edge> = []
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (slug, origin) in origins {
                guard let position = nodePositions[slug] else { continue }
                let old = nodes[position].frame.origin
                let dx = origin.x - old.x
                let dy = origin.y - old.y
                guard dx != 0 || dy != 0 else { continue }
                nodes[position].frame.origin = origin
                nodes[position].inputPort = nodes[position].inputPort.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
                nodes[position].outputPorts = nodes[position].outputPorts.mapValues {
                    CGPoint(x: $0.x + dx, y: $0.y + dy)
                }
                nodeLayers[position].move(to: origin)
                dirtyEdges.formUnion(incidentEdges[slug] ?? [])
            }
            edgeSet.update(dirtyEdges.compactMap(currentGeometry(of:)))
            CATransaction.commit()
            hitIndexIsStale = true
        }

        public func nodeFrame(_ slug: Slug) -> CGRect? {
            nodePositions[slug].map { nodes[$0].frame }
        }

        /// The node as currently drawn (after local drags).
        public func currentNode(_ slug: Slug) -> CanvasNode? {
            nodePositions[slug].map { nodes[$0] }
        }

        public var currentNodes: [CanvasNode] {
            nodes
        }

        public var currentEdges: [CanvasEdge] {
            edgeSet.edges
        }

        // MARK: Diff

        /// Moves the canvas to `newScene`, touching only what changed (ADR 0027 §4).
        public func apply(scene newScene: CanvasScene) {
            let diff = CanvasSceneDiff(oldNodes: nodes, oldEdges: edgeSet.edges, new: newScene)
            defer { scene = newScene }
            guard !diff.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let connected = CanvasSceneDiff.connectedPorts(newScene.edges.map(\.edge))
            let alive = Set(newScene.nodes.map(\.slug))
            var reusable: [Slug: NodeLayer] = [:]
            for layer in nodeLayers {
                guard let slug = layer.slug else { continue }
                if diff.isUnrelated || !alive.contains(slug) || diff.rebuiltNodes.contains(slug) {
                    layer.removeFromSuperlayer()
                } else {
                    reusable[slug] = layer
                }
            }
            selection.formIntersection(alive)
            interaction = interaction.filter { alive.contains($0.key) }
            emphasizedPorts = emphasizedPorts.filter { alive.contains($0.key) }
            nodeLayers = newScene.nodes.enumerated().map { index, node in
                guard let layer = reusable[node.slug] else {
                    return makeNodeLayer(node, index: index, connected: connected)
                }
                layer.nodeIndex = index
                if diff.updatedNodes.contains(node.slug) {
                    layer.update(node: node, style: style)
                }
                if diff.movedNodes.contains(node.slug) {
                    layer.move(to: node.frame.origin)
                }
                if diff.connectedChanged.contains(node.slug) {
                    layer.setConnected(connected[node.slug] ?? [], style: style)
                }
                return layer
            }
            nodes = newScene.nodes
            nodePositions = newScene.nodeIndex
            connectedCache = connected
            if diff.isUnrelated {
                edgeSet.group.removeFromSuperlayer()
                edgeSet = EdgeLayerSet(edges: newScene.edges, style: style)
                canvasLayer.insertSublayer(edgeSet.group, at: gridLayer == nil ? 0 : 1)
            } else {
                edgeSet.apply(newScene.edges, rerouted: diff.reroutedEdges)
            }
            if runOverlay != nil {
                edgeSet.setRunStyles(runEdgeStyles())
            }
            incidentEdges = Self.incidentEdges(newScene.edges)
            hitIndexIsStale = true
            growGridIfNeeded(newScene.bounds)
            (view as? LayerTreeCanvasView)?.invalidateAccessibilityElements()
        }

        private func growGridIfNeeded(_ bounds: CGRect) {
            guard let gridLayer, !bounds.isEmpty else { return }
            let safe = gridLayer.frame.insetBy(dx: LayerTreeGrid.margin / 4, dy: LayerTreeGrid.margin / 4)
            guard !safe.contains(bounds) else { return }
            let grid = LayerTreeGrid.makeLayer(covering: bounds, style: style)
            grid.isHidden = gridLayer.isHidden
            canvasLayer.replaceSublayer(gridLayer, with: grid)
            self.gridLayer = grid
        }

        /// Shows or hides the dot grid ("Show grid", DESIGN §6).
        public var showsGrid: Bool {
            get { !(gridLayer?.isHidden ?? true) }
            set {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                gridLayer?.isHidden = !newValue
                CATransaction.commit()
            }
        }

        // MARK: Geometry

        /// The edge's endpoints recomputed from the current node geometry.
        func currentGeometry(of edge: Edge) -> CanvasEdge? {
            guard let from = nodePositions[edge.from], let to = nodePositions[edge.to],
                  let start = nodes[from].outputPorts[edge.port], let end = nodes[to].inputPort
            else { return nil }
            return CanvasEdge(edge: edge, start: start, end: end)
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

        private static func incidentEdges(_ edges: [CanvasEdge]) -> [Slug: [Edge]] {
            var incident: [Slug: [Edge]] = [:]
            for edge in edges.map(\.edge) {
                incident[edge.from, default: []].append(edge)
                if edge.to != edge.from {
                    incident[edge.to, default: []].append(edge)
                }
            }
            return incident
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

    /// Per-node interaction state the controller drives (DESIGN §3).
    struct NodeInteraction: Equatable {
        var hovered = false
        var dragging = false
        var dropTarget = false

        var isEmpty: Bool {
            self == NodeInteraction()
        }
    }
#endif
