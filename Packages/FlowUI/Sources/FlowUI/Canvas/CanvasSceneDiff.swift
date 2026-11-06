// CanvasSceneDiff — what changed between two scenes, by slug and edge identity (ADR 0027 §4: "the renderer
// diffs the new `CanvasScene` against the old one and touches only changed layers").
//
// Pure value logic, tested by `swift test` on macOS; `LayerTreeRenderer.apply(scene:)` executes the plan.

import CoreGraphics
import FlowEngine

/// The plan for moving the canvas from one scene to the next.
///
/// Node buckets are disjoint: a node is added, removed, rebuilt (its layer structure changed: type, height,
/// or port set), or kept — and a kept node may be `moved` and/or `updated` (text, subtitle warning, badge, enabled).
/// Edges are
/// added, removed or `rerouted` (same identity, different endpoints). `connectedChanged` lists the kept
/// nodes whose connected-port set changed, so only their port fills are restyled.
public struct CanvasSceneDiff: Sendable, Equatable {
    public var addedNodes: [Slug] = []
    public var removedNodes: Set<Slug> = []
    public var rebuiltNodes: Set<Slug> = []
    public var movedNodes: Set<Slug> = []
    public var updatedNodes: Set<Slug> = []
    public var connectedChanged: Set<Slug> = []
    public var addedEdges: [Edge] = []
    public var removedEdges: Set<Edge> = []
    public var reroutedEdges: Set<Edge> = []
    /// The two scenes share no node: rebuilding everything is cheaper than diffing (a different Flow).
    public var isUnrelated = false

    public var isEmpty: Bool {
        !isUnrelated && addedNodes.isEmpty && removedNodes.isEmpty && rebuiltNodes.isEmpty && movedNodes.isEmpty
            && updatedNodes.isEmpty && connectedChanged.isEmpty && addedEdges.isEmpty && removedEdges.isEmpty
            && reroutedEdges.isEmpty
    }

    public init() {}

    /// Diffs `old` (the geometry currently on screen, which may include local drags) against `new`.
    public init(from old: CanvasScene, to new: CanvasScene) {
        self.init(oldNodes: old.nodes, oldEdges: old.edges, new: new)
    }

    public init(oldNodes: [CanvasNode], oldEdges: [CanvasEdge], new: CanvasScene) {
        let oldBySlug = Dictionary(oldNodes.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        if !oldNodes.isEmpty, !new.nodes.isEmpty, !new.nodes.contains(where: { oldBySlug[$0.slug] != nil }) {
            isUnrelated = true
            return
        }
        let newSlugs = Set(new.nodes.map(\.slug))
        removedNodes = Set(oldNodes.map(\.slug)).subtracting(newSlugs)
        for node in new.nodes {
            guard let previous = oldBySlug[node.slug] else {
                addedNodes.append(node.slug)
                continue
            }
            if Self.needsRebuild(previous, node) {
                rebuiltNodes.insert(node.slug)
                continue
            }
            if previous.frame.origin != node.frame.origin {
                movedNodes.insert(node.slug)
            }
            if Self.contentDiffers(previous, node) {
                updatedNodes.insert(node.slug)
            }
        }
        diffEdges(old: oldEdges, new: new.edges)
        let oldConnected = Self.connectedPorts(oldEdges.map(\.edge))
        let newConnected = Self.connectedPorts(new.edges.map(\.edge))
        for node in new.nodes where oldBySlug[node.slug] != nil && !rebuiltNodes.contains(node.slug) {
            if oldConnected[node.slug] ?? [] != newConnected[node.slug] ?? [] {
                connectedChanged.insert(node.slug)
            }
        }
    }

    private mutating func diffEdges(old: [CanvasEdge], new: [CanvasEdge]) {
        let oldByEdge = Dictionary(old.map { ($0.edge, $0) }, uniquingKeysWith: { first, _ in first })
        let newEdges = Set(new.map(\.edge))
        removedEdges = Set(old.map(\.edge)).subtracting(newEdges)
        for edge in new {
            guard let previous = oldByEdge[edge.edge] else {
                addedEdges.append(edge.edge)
                continue
            }
            if previous.start != edge.start || previous.end != edge.end {
                reroutedEdges.insert(edge.edge)
            }
        }
    }

    /// The node's layer tree must be rebuilt: its type (icon, stripe, input port), its height (footer
    /// shown or hidden) or its output-port set changed.
    static func needsRebuild(_ old: CanvasNode, _ new: CanvasNode) -> Bool {
        old.type != new.type || old.frame.size != new.frame.size
            || Set(old.outputPorts.keys) != Set(new.outputPorts.keys) || (old.inputPort == nil) !=
            (new.inputPort == nil)
    }

    /// Text (with the subtitle's warning part and full form, D-93), badge or enabled state differ (an
    /// in-place restyle).
    static func contentDiffers(_ old: CanvasNode, _ new: CanvasNode) -> Bool {
        old.name != new.name || old.subtitleLine != new.subtitleLine || old.footer != new.footer
            || old.badge != new.badge || old.enabled != new.enabled || old.errorMessage != new.errorMessage
    }

    /// Connected ports per node: `.input` when an edge arrives, the output port when one leaves.
    static func connectedPorts(_ edges: [Edge]) -> [Slug: Set<CanvasPortKey>] {
        var result: [Slug: Set<CanvasPortKey>] = [:]
        for edge in edges {
            result[edge.from, default: []].insert(.output(edge.port))
            result[edge.to, default: []].insert(.input)
        }
        return result
    }
}

/// A port of one node: its input, or one of its outputs.
public enum CanvasPortKey: Sendable, Hashable {
    case input
    case output(FlowEngine.Port)
}
