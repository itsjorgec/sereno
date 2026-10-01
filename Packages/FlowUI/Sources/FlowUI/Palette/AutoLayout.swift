// AutoLayout — DESIGN §5 "Auto-layout" (⇧⌥L): layered top-down, 340 pt column pitch, 140 pt row pitch. Pure and
// UIKit-free. Layers are longest-path depths over `FlowGraph.topologicalOrder()`; one barycentre pass orders each
// layer by the mean position of its predecessors (stable: ties keep the nodes' current left-to-right order);
// the layout is centred on the targets' current bounding box and keeps its top edge (`mockups/01-canvas.html`
// `autoLayout`).

import CoreGraphics
import FlowEngine

public enum AutoLayout {
    /// Distance between neighbours in one layer (DESIGN §5).
    public static let columnPitch = 340.0
    /// Distance between layers (DESIGN §5).
    public static let rowPitch = 140.0

    /// The layer (0 = top) of every target: the longest path from a target without target predecessors.
    public static func layers(in flow: Flow, targets: Set<Slug>? = nil) -> [Slug: Int] {
        let order = orderedTargets(in: flow, targets: targets)
        let members = Set(order)
        let graph = flow.graph
        var depth: [Slug: Int] = [:]
        for slug in order {
            let above = graph.predecessors(of: slug).compactMap { members.contains($0) ? depth[$0] : nil }
            depth[slug] = (above.max() ?? -1) + 1
        }
        return depth
    }

    /// New top-left positions for `targets` (every action when `nil` or empty); empty when fewer than two nodes
    /// would move (nothing to lay out).
    public static func positions(in flow: Flow, targets: Set<Slug>? = nil) -> [Slug: Point] {
        let order = orderedTargets(in: flow, targets: targets)
        guard order.count >= 2 else { return [:] }
        let actions = Dictionary(flow.actions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = reduceCrossings(
            initialRows(order, depth: layers(in: flow, targets: targets), actions: actions),
            flow
        )

        let nodeWidth = FlowPlacement.nodeWidth
        let xs = order.compactMap { actions[$0]?.position.x }
        let centre = ((xs.min() ?? 0) + (xs.max() ?? 0) + nodeWidth) / 2
        let top = order.compactMap { actions[$0]?.position.y }.min() ?? 0
        var result: [Slug: Point] = [:]
        for (layer, row) in rows.enumerated() {
            for (index, slug) in row.enumerated() {
                let offset = (Double(index) - Double(row.count - 1) / 2) * columnPitch
                result[slug] = Point(
                    x: (centre + offset - nodeWidth / 2).rounded(),
                    y: (top + Double(layer) * rowPitch).rounded()
                )
            }
        }
        return result
    }

    /// Layers top to bottom; inside a layer the nodes' current left-to-right order, then top to bottom, then graph
    /// order.
    private static func initialRows(_ order: [Slug], depth: [Slug: Int], actions: [Slug: Action]) -> [[Slug]] {
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        var rows: [[Slug]] = []
        for slug in order {
            let layer = depth[slug] ?? 0
            while rows.count <= layer {
                rows.append([])
            }
            rows[layer].append(slug)
        }
        return rows.map { row in
            row.sorted { lhs, rhs in
                let left = actions[lhs]?.position ?? .zero
                let right = actions[rhs]?.position ?? .zero
                if left.x != right.x {
                    return left.x < right.x
                }
                if left.y != right.y {
                    return left.y < right.y
                }
                return rank[lhs, default: 0] < rank[rhs, default: 0]
            }
        }
    }

    /// One barycentre pass, top layer down: a node sits at the mean slot of its predecessors above; nodes without
    /// one keep their own slot. The sort is stable.
    private static func reduceCrossings(_ initial: [[Slug]], _ flow: Flow) -> [[Slug]] {
        struct Keyed {
            let slug: Slug
            let key: Double
            let index: Int
        }
        let graph = flow.graph
        var rows = initial
        var slot: [Slug: Double] = [:]
        for (index, slug) in (rows.first ?? []).enumerated() {
            slot[slug] = Double(index)
        }
        for layer in rows.indices.dropFirst() {
            let keyed = rows[layer].enumerated().map { index, slug -> Keyed in
                let above = graph.predecessors(of: slug).compactMap { slot[$0] }
                let key = above.isEmpty ? Double(index) : above.reduce(0, +) / Double(above.count)
                return Keyed(slug: slug, key: key, index: index)
            }
            rows[layer] = keyed.sorted { $0.key != $1.key ? $0.key < $1.key : $0.index < $1.index }.map(\.slug)
            for (index, slug) in rows[layer].enumerated() {
                slot[slug] = Double(index)
            }
        }
        return rows
    }

    /// The targets in graph order (`topologicalOrder()`), limited to `targets` when non-empty.
    private static func orderedTargets(in flow: Flow, targets: Set<Slug>?) -> [Slug] {
        let order = flow.graph.topologicalOrder()
        guard let targets, !targets.isEmpty else { return order }
        return order.filter { targets.contains($0) }
    }
}
