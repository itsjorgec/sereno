// FlowGraph — precomputed adjacency over a Flow (PRD §6.1, DESIGN §5, §7).

/// A read-only adjacency view of a ``Flow``, built once and queried many times (PRD §6.1).
///
/// Every query is deterministic: successor and predecessor lists keep edge declaration order with
/// duplicates removed, and ordered results break ties by canvas position then slug.
public struct FlowGraph: Sendable {
    private let actionsBySlug: [Slug: Action]
    private let orderedSlugs: [Slug]
    private let successorsBySlug: [Slug: [Slug]]
    private let predecessorsBySlug: [Slug: [Slug]]
    private let outgoingBySlug: [Slug: [Edge]]
    private let incomingBySlug: [Slug: [Edge]]

    /// The actions that start a Run, in declaration order (PRD §7.1).
    public let triggers: [Action]

    /// Builds the adjacency of `flow`. Edges whose endpoints are unknown are kept in the adjacency
    /// lists so ``Flow/validate()`` can report them; they simply resolve to no action.
    public init(_ flow: Flow) {
        actionsBySlug = Dictionary(flow.actions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        orderedSlugs = flow.actions.map(\.slug)
        triggers = flow.actions.filter(\.isTrigger)

        var outgoing: [Slug: [Edge]] = [:]
        var incoming: [Slug: [Edge]] = [:]
        var successors: [Slug: [Slug]] = [:]
        var predecessors: [Slug: [Slug]] = [:]
        for edge in flow.edges {
            outgoing[edge.from, default: []].append(edge)
            incoming[edge.to, default: []].append(edge)
            if !(successors[edge.from]?.contains(edge.to) ?? false) {
                successors[edge.from, default: []].append(edge.to)
            }
            if !(predecessors[edge.to]?.contains(edge.from) ?? false) {
                predecessors[edge.to, default: []].append(edge.from)
            }
        }
        outgoingBySlug = outgoing
        incomingBySlug = incoming
        successorsBySlug = successors
        predecessorsBySlug = predecessors
    }

    // MARK: - Lookup

    /// The action with `slug`, or `nil` when the Flow has none.
    public func action(_ slug: Slug) -> Action? {
        actionsBySlug[slug]
    }

    /// Every action slug in declaration order.
    public var slugs: [Slug] {
        orderedSlugs
    }

    /// The edges leaving `slug`, in declaration order.
    public func outgoingEdges(from slug: Slug) -> [Edge] {
        outgoingBySlug[slug] ?? []
    }

    /// The edges arriving at `slug`, in declaration order.
    public func incomingEdges(to slug: Slug) -> [Edge] {
        incomingBySlug[slug] ?? []
    }

    /// The distinct actions feeding `slug` directly, in edge declaration order.
    public func predecessors(of slug: Slug) -> [Slug] {
        predecessorsBySlug[slug] ?? []
    }

    /// The distinct actions `slug` feeds directly, in edge declaration order.
    public func successors(of slug: Slug) -> [Slug] {
        successorsBySlug[slug] ?? []
    }

    // MARK: - Reachability

    /// Every action upstream of `slug` on any path — the set addressable from its templates
    /// (PRD §6.1; mirrors `upstreamSlugs` in `mockups/shared/sample-flow.js`).
    ///
    /// Sibling branches are excluded: they are reachable from a shared ancestor but not upstream, so
    /// their references resolve to `null` at run time (PRD §6.1, DESIGN §8).
    public func ancestors(of slug: Slug) -> Set<Slug> {
        traverse(from: slug) { predecessors(of: $0) }
    }

    /// Every action downstream of `slug` on any path.
    public func descendants(of slug: Slug) -> Set<Slug> {
        traverse(from: slug) { successors(of: $0) }
    }

    /// Whether `slug` is upstream of `other` on any path (PRD §6.1).
    public func isUpstream(_ slug: Slug, of other: Slug) -> Bool {
        ancestors(of: other).contains(slug)
    }

    /// Whether `slug` can be reached from any trigger, the test behind the `unreachableAction`
    /// warning (PRD §6.1, §7.2 A8). A trigger is reachable from itself.
    public func isReachableFromTrigger(_ slug: Slug) -> Bool {
        reachableFromTriggers.contains(slug)
    }

    /// Every slug reachable from a trigger, triggers included.
    public var reachableFromTriggers: Set<Slug> {
        var seen = Set(triggers.map(\.slug))
        var queue = Array(seen)
        while let current = queue.popLast() {
            for next in successors(of: current) where seen.insert(next).inserted {
                queue.append(next)
            }
        }
        return seen
    }

    private func traverse(from slug: Slug, step: (Slug) -> [Slug]) -> Set<Slug> {
        var seen: Set<Slug> = []
        var queue = [slug]
        while let current = queue.popLast() {
            for next in step(current) where next != slug && seen.insert(next).inserted {
                queue.append(next)
            }
        }
        return seen
    }

    // MARK: - Ordering

    /// A deterministic topological order over the actions — the graph order ⇥ walks (PRD §11.5,
    /// DESIGN §7).
    ///
    /// Kahn's algorithm; among the actions whose predecessors are all placed, the next one is the
    /// topmost (`position.y`), then the leftmost (`position.x`), then the lowest slug. Actions that
    /// never become ready — the ones inside a cycle, plus anything only reachable through one — are
    /// appended at the end in that same tie-break order, so every action appears exactly once.
    public func topologicalOrder() -> [Slug] {
        var remaining: [Slug: Int] = [:]
        for slug in orderedSlugs {
            remaining[slug] = predecessors(of: slug).filter { actionsBySlug[$0] != nil }.count
        }
        var ready = orderedSlugs.filter { remaining[$0] == 0 }.sorted(by: precedes)
        var order: [Slug] = []
        order.reserveCapacity(orderedSlugs.count)
        while !ready.isEmpty {
            let current = ready.removeFirst()
            order.append(current)
            remaining[current] = nil
            for next in successors(of: current) {
                guard let count = remaining[next] else { continue }
                remaining[next] = count - 1
                if count - 1 == 0 {
                    insert(next, into: &ready)
                }
            }
        }
        let stranded = orderedSlugs.filter { remaining[$0] != nil }.sorted(by: precedes)
        return order + stranded
    }

    private func insert(_ slug: Slug, into ready: inout [Slug]) {
        let index = ready.firstIndex { precedes(slug, $0) } ?? ready.endIndex
        ready.insert(slug, at: index)
    }

    /// The ⇥ tie-break: topmost, then leftmost, then lowest slug (DESIGN §7).
    private func precedes(_ lhs: Slug, _ rhs: Slug) -> Bool {
        let left = actionsBySlug[lhs]?.position ?? .zero
        let right = actionsBySlug[rhs]?.position ?? .zero
        if left.y != right.y {
            return left.y < right.y
        }
        if left.x != right.x {
            return left.x < right.x
        }
        return lhs < rhs
    }

    // MARK: - Cycles

    /// One representative cycle per strongly connected component, each listed as the slugs of the
    /// loop in order (PRD §7.2 A8: a warning at save time, a hard stop at run time; ADR 0006).
    ///
    /// Empty for an acyclic Flow. A component that contains several distinct loops reports only one
    /// of them — enough to flag the component to the author.
    public func cycles() -> [[Slug]] {
        stronglyConnectedComponents()
            .compactMap { component -> [Slug]? in
                if component.count > 1 {
                    return representativeCycle(in: Set(component))
                }
                guard let only = component.first, successors(of: only).contains(only) else { return nil }
                return [only]
            }
            .sorted { $0.lexicographicallyPrecedes($1) }
    }

    /// Tarjan's strongly connected components over the declaration-ordered actions.
    private func stronglyConnectedComponents() -> [[Slug]] {
        var counter = 0
        var index: [Slug: Int] = [:]
        var lowLink: [Slug: Int] = [:]
        var onStack: Set<Slug> = []
        var stack: [Slug] = []
        var components: [[Slug]] = []

        func visit(_ slug: Slug) {
            index[slug] = counter
            lowLink[slug] = counter
            counter += 1
            stack.append(slug)
            onStack.insert(slug)
            for next in successors(of: slug) where actionsBySlug[next] != nil {
                if index[next] == nil {
                    visit(next)
                    lowLink[slug] = min(lowLink[slug] ?? 0, lowLink[next] ?? 0)
                } else if onStack.contains(next) {
                    lowLink[slug] = min(lowLink[slug] ?? 0, index[next] ?? 0)
                }
            }
            guard lowLink[slug] == index[slug] else { return }
            var component: [Slug] = []
            while let top = stack.popLast() {
                onStack.remove(top)
                component.append(top)
                if top == slug {
                    break
                }
            }
            components.append(component)
        }

        for slug in orderedSlugs where index[slug] == nil {
            visit(slug)
        }
        return components
    }

    /// The shortest loop inside `component`, starting from its lowest slug.
    private func representativeCycle(in component: Set<Slug>) -> [Slug]? {
        guard let start = component.min() else { return nil }
        var parent: [Slug: Slug] = [:]
        var visited: Set<Slug> = [start]
        var queue = [start]
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            for next in successors(of: current) where component.contains(next) {
                if next == start {
                    return path(to: current, parent: parent)
                }
                if visited.insert(next).inserted {
                    parent[next] = current
                    queue.append(next)
                }
            }
        }
        return nil
    }

    private func path(to slug: Slug, parent: [Slug: Slug]) -> [Slug] {
        var path = [slug]
        var cursor = slug
        while let previous = parent[cursor] {
            path.append(previous)
            cursor = previous
        }
        return path.reversed()
    }
}
