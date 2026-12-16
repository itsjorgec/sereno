// CanvasScene — the renderer-independent picture of a Flow the canvas draws (PRD §11.11, ADR 0015).
//
// A scene is an immutable snapshot: node frames, port centres, edge endpoints and control points, all in
// canvas points, plus a spatial index for hit-testing. Renderers keep their own mutable copies of whatever
// they let the user drag; the scene is the input they were built from.

import CoreGraphics
import FlowEngine
import FlowFormat
import Foundation

/// Last-run badge on a node (DESIGN §3). The perf fixture has no runs, so every node is `.never`; renderers
/// still draw the badge so the per-node cost is realistic.
public enum CanvasBadge: String, Sendable, Hashable, CaseIterable {
    /// `waiting`: a hollow `accent` ring with no pulse, an Approval waiting for its answer (D-142).
    case never, ok, error, running, waiting
}

/// One node as laid out on the canvas.
public struct CanvasNode: Sendable, Hashable, Identifiable {
    public var id: Slug {
        slug
    }

    public var slug: Slug
    public var name: String
    /// One-line summary under the name; derived from type and config (DESIGN §3), with its full form and
    /// warning part (D-93).
    public var subtitleLine: CanvasSubtitle
    /// The summary as drawn. Setting it replaces the line with plain text.
    public var subtitle: String {
        get { subtitleLine.text }
        set { subtitleLine = CanvasSubtitle(text: newValue) }
    }

    public var type: ActionType
    public var category: ActionCategory
    /// Footer line when present (a note and/or "Flow return" — D-06).
    public var footer: String?
    /// The raw note and the Flow-return flag the footer was built from, so a run overlay can prefix the
    /// error message without re-reading the Flow (DESIGN §9).
    public var notes: String
    public var isReturn: Bool
    /// The selected run's error for this node; the footer then starts with it, in `danger` (DESIGN §9).
    public var errorMessage: String?
    public var badge: CanvasBadge
    public var enabled: Bool
    /// Frame in canvas points (DESIGN §3: 280 pt wide, content-driven height).
    public var frame: CGRect
    /// Top-centre input port; `nil` for triggers (D-02).
    public var inputPort: CGPoint?
    /// Output-port centres along the bottom edge, including `error` only when an edge leaves it.
    public var outputPorts: [FlowEngine.Port: CGPoint]
    /// The Webhook trigger's test listener runs: the footer is drawn in `accent` (D-180, the D-142 look).
    public var isListening = false

    public init(
        slug: Slug,
        name: String,
        subtitle: String,
        type: ActionType,
        footer: String? = nil,
        notes: String = "",
        isReturn: Bool = false,
        errorMessage: String? = nil,
        badge: CanvasBadge = .never,
        enabled: Bool = true,
        frame: CGRect,
        inputPort: CGPoint?,
        outputPorts: [FlowEngine.Port: CGPoint]
    ) {
        self.slug = slug
        self.name = name
        subtitleLine = CanvasSubtitle(text: subtitle)
        self.type = type
        category = type.category
        self.footer = footer
        self.notes = notes
        self.isReturn = isReturn
        self.errorMessage = errorMessage
        self.badge = badge
        self.enabled = enabled
        self.frame = frame
        self.inputPort = inputPort
        self.outputPorts = outputPorts
    }
}

/// One edge with its bezier endpoints and control points (DESIGN §4). The path itself is built and cached
/// by the renderer (`CGPath` is neither `Sendable` nor `Hashable`).
public struct CanvasEdge: Sendable, Hashable, Identifiable {
    public var id: Edge {
        edge
    }

    public var edge: Edge
    public var start: CGPoint
    public var control1: CGPoint
    public var control2: CGPoint
    public var end: CGPoint

    public init(edge: Edge, start: CGPoint, end: CGPoint) {
        self.edge = edge
        self.start = start
        self.end = end
        (control1, control2) = CanvasGeometry.edgeControlPoints(from: start, to: end)
    }

    /// Bounding box of the four bezier points, grown by half the 14 pt hit path — a conservative bound for
    /// the curve and for hit-testing it (DESIGN §4).
    public var bounds: CGRect {
        let xs = [start.x, control1.x, control2.x, end.x]
        let ys = [start.y, control1.y, control2.y, end.y]
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
            return .null
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -CanvasGeometry.edgeHitWidth / 2, dy: -CanvasGeometry.edgeHitWidth / 2)
    }

    /// Builds the cubic bezier path (DESIGN §4).
    public func makePath() -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addCurve(to: end, control1: control1, control2: control2)
        return path
    }
}

/// Everything a renderer needs to draw a Flow, built once from a `Flow` or a `.flow.json` document.
public struct CanvasScene: Sendable, Hashable {
    public var nodes: [CanvasNode]
    public var edges: [CanvasEdge]
    /// Union of every node frame and edge bound.
    public var bounds: CGRect
    /// Index of each node in `nodes`, by slug.
    public var nodeIndex: [Slug: Int]
    /// Grid index over node frames; ids are indexes into `nodes`.
    public var nodeSpatialIndex: CanvasSpatialIndex
    /// Grid index over edge bounds; ids are indexes into `edges`. Both indexes describe the scene as built:
    /// a renderer that moves nodes keeps its own current geometry and indexes.
    public var edgeSpatialIndex: CanvasSpatialIndex

    public init(nodes: [CanvasNode], edges: [CanvasEdge]) {
        self.nodes = nodes
        self.edges = edges
        nodeIndex = Dictionary(nodes.enumerated().map { ($1.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let nodeRects = nodes.enumerated().map { CanvasSpatialIndex.Item(id: $0, rect: $1.frame) }
        let edgeRects = edges.enumerated().map { CanvasSpatialIndex.Item(id: $0, rect: $1.bounds) }
        var union = CGRect.null
        for rect in nodeRects.map(\.rect) + edgeRects.map(\.rect) {
            union = union.union(rect)
        }
        bounds = union.isNull ? .zero : union
        nodeSpatialIndex = CanvasSpatialIndex(items: nodeRects)
        edgeSpatialIndex = CanvasSpatialIndex(items: edgeRects)
    }

    /// Lays out `flow` (DESIGN §3–§4). Edges whose endpoints are missing or whose port the source lacks are
    /// dropped; `Flow.validate()` reports those, the canvas just does not draw them.
    ///
    /// With a run overlay, each node's badge shows its execution status and a failed node's footer starts
    /// with the error message (DESIGN §9); dimming and edge styles are the renderer's (`CanvasRunStyle`).
    ///
    /// `devices` gives device nodes their names (D-93); a node's text depends only on names, rooms and types,
    /// never on live values, so a state change in the Home does not rebuild the scene. `measure` fits each
    /// subtitle to the node, narrower beside a run's duration label (cached per string, D-93); pass the same
    /// measure to every build so its cache is reused (`CanvasController` does).
    public init(
        flow: Flow,
        overlay: CanvasRunOverlay? = nil,
        devices: CanvasDeviceNames = .notLoaded,
        measure: CanvasTextMeasure = .subtitle
    ) {
        var errorPortUsers: Set<Slug> = []
        for edge in flow.edges where edge.port == .error {
            errorPortUsers.insert(edge.from)
        }
        let nodes = flow.actions.map { action -> CanvasNode in
            let isReturn = flow.returnAction == action.slug
            let run = CanvasRunStyle.node(action.slug, in: overlay)
            let listening = devices.listenFooters[action.slug]
            let runNote = [run.note, listening].compactMap(\.self).joined(separator: " \u{00B7} ")
            let footer = CanvasSubtitles.footer(
                notes: action.notes, isReturn: isReturn, errorMessage: run.errorMessage,
                runNote: runNote.isEmpty ? nil : runNote
            )
            let frame = CanvasGeometry.nodeFrame(at: action.position, hasFooter: footer != nil)
            var ports = action.type.outputPorts
            if action.type.hasErrorPort, errorPortUsers.contains(action.slug) {
                ports.append(.error)
            }
            // A run's duration label shares the subtitle line (`NodeLayer.subtitleFrame`), so the line is fitted
            // to what is left beside it (D-93: the value stays whole, the name shortens, the tooltip has it all).
            let fit = run.durationText == nil ? measure : measure.narrowed(by: CanvasGeometry.durationReserve)
            let subtitle = CanvasSubtitles.subtitle(for: action, devices: devices, measure: fit)
            var node = CanvasNode(
                slug: action.slug,
                name: action.name,
                subtitle: subtitle.text,
                type: action.type,
                footer: footer,
                notes: action.notes,
                isReturn: isReturn,
                errorMessage: run.errorMessage,
                badge: run.badge,
                enabled: action.enabled,
                frame: frame,
                inputPort: action.type.hasInputPort ? CanvasGeometry.inputPortCenter(in: frame) : nil,
                outputPorts: CanvasGeometry.outputPortCenters(for: ports, in: frame)
            )
            node.subtitleLine = subtitle
            node.isListening = listening != nil
            return node
        }
        let bySlug = Dictionary(nodes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let edges = flow.edges.compactMap { edge -> CanvasEdge? in
            guard let start = bySlug[edge.from]?.outputPorts[edge.port], let end = bySlug[edge.to]?.inputPort else {
                return nil
            }
            return CanvasEdge(edge: edge, start: start, end: end)
        }
        self.init(nodes: nodes, edges: edges)
    }

    /// Lays out a decoded `.flow.json` document without importing it (no device mapping needed).
    public init(document: FlowDocument) {
        let flow = Flow(
            slug: document.flow.slug,
            name: document.flow.name,
            actions: document.actions.map { entry in
                Action(
                    slug: entry.slug,
                    type: entry.type,
                    name: entry.name,
                    config: entry.config,
                    position: entry.position,
                    notes: entry.notes ?? "",
                    enabled: entry.enabled ?? true
                )
            },
            edges: document.edges,
            returnAction: document.flow.returnAction
        )
        self.init(flow: flow)
    }

    /// Decodes and lays out a `.flow.json` file (`Fixtures/perf-500x800.flow.json` for PRD §11.11).
    public static func load(from url: URL) throws -> CanvasScene {
        let data = try Data(contentsOf: url)
        return try CanvasScene(document: FlowFormat.decode(data))
    }

    /// The first `count` nodes and only the edges between them — the 100-node first-paint case of PRD §11.11
    /// is the 500-node fixture cut to its first 100 nodes.
    public func prefix(nodeCount count: Int) -> CanvasScene {
        let kept = Array(nodes.prefix(count))
        let slugs = Set(kept.map(\.slug))
        let edges = edges.filter { slugs.contains($0.edge.from) && slugs.contains($0.edge.to) }
        return CanvasScene(nodes: kept, edges: edges)
    }

    public func node(_ slug: Slug) -> CanvasNode? {
        nodeIndex[slug].map { nodes[$0] }
    }
}

/// A uniform grid over rectangles for sub-millisecond hit-testing and visible-rect culling (PRD §11.11).
/// The renderer and the controller share it (ADR 0015: never `CALayer.hitTest`).
public struct CanvasSpatialIndex: Sendable, Hashable {
    public struct Item: Sendable, Hashable {
        public var id: Int
        public var rect: CGRect

        public init(id: Int, rect: CGRect) {
            self.id = id
            self.rect = rect
        }
    }

    public let cellSize: CGFloat
    public let items: [Item]
    private var cells: [Cell: [Int]]

    private struct Cell: Hashable {
        var x: Int
        var y: Int
    }

    public init(items: [Item], cellSize: CGFloat = 256) {
        self.items = items
        self.cellSize = cellSize
        var cells: [Cell: [Int]] = [:]
        for (index, item) in items.enumerated() where !item.rect.isNull {
            for cell in CanvasSpatialIndex.cells(covering: item.rect, cellSize: cellSize) {
                cells[cell, default: []].append(index)
            }
        }
        self.cells = cells
    }

    /// Ids of every item whose rect contains `point`, in insertion order.
    public func ids(containing point: CGPoint) -> [Int] {
        let cell = Cell(x: Int((point.x / cellSize).rounded(.down)), y: Int((point.y / cellSize).rounded(.down)))
        guard let candidates = cells[cell] else { return [] }
        return candidates.compactMap { items[$0].rect.contains(point) ? items[$0].id : nil }
    }

    /// Ids of every item whose rect intersects `rect`, each once, in insertion order.
    public func ids(intersecting rect: CGRect) -> [Int] {
        var seen: Set<Int> = []
        var result: [Int] = []
        for cell in CanvasSpatialIndex.cells(covering: rect, cellSize: cellSize) {
            for index in cells[cell] ?? [] where items[index].rect.intersects(rect) && seen.insert(index).inserted {
                result.append(items[index].id)
            }
        }
        return result
    }

    private static func cells(covering rect: CGRect, cellSize: CGFloat) -> [Cell] {
        guard !rect.isNull, !rect.isInfinite else { return [] }
        let minX = Int((rect.minX / cellSize).rounded(.down))
        let maxX = Int((rect.maxX / cellSize).rounded(.down))
        let minY = Int((rect.minY / cellSize).rounded(.down))
        let maxY = Int((rect.maxY / cellSize).rounded(.down))
        var result: [Cell] = []
        result.reserveCapacity((maxX - minX + 1) * (maxY - minY + 1))
        for y in minY ... maxY {
            for x in minX ... maxX {
                result.append(Cell(x: x, y: y))
            }
        }
        return result
    }
}
