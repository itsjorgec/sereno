// Flow editing — pure, value-semantic graph edits (DESIGN §5, D-04, D-12).
//
// Every operation returns a new `Flow`; nothing mutates in place, so the undo stack (DESIGN §12
// component 6) can simply keep the previous value.

public extension Flow {
    /// The Flow without `slug`.
    ///
    /// With `reconnecting: true` (⌫, D-04, DESIGN §5) the graph is stitched back together: for every
    /// incoming edge `X —p→ B` and every outgoing edge `B —q→ Y`, a new edge `X —p→ Y` is added, so
    /// `A → B → C` minus `B` becomes `A → C` and the incoming port is what survives. Edges leaving
    /// `B`'s `error` port are dropped rather than reconnected — an error branch is not the
    /// continuation of the happy path. Reconnections that would be illegal (a self-edge, an edge
    /// into a trigger, or a port the source type does not offer) are skipped, and duplicates are
    /// removed. With `reconnecting: false` (⇧⌫) the gap is left.
    ///
    /// A `returnAction` pointing at the removed action is cleared (D-06).
    func removingAction(_ slug: Slug, reconnecting: Bool) -> Flow {
        guard actions.contains(where: { $0.slug == slug }) else { return self }
        var result = self
        if reconnecting {
            result.edges += reconnectionEdges(around: slug)
        }
        result.actions.removeAll { $0.slug == slug }
        result.edges.removeAll { $0.from == slug || $0.to == slug }
        if result.returnAction == slug {
            result.returnAction = nil
        }
        return result.normalized()
    }

    /// The edges that bridge `slug`'s predecessors to its successors (D-04).
    private func reconnectionEdges(around slug: Slug) -> [Edge] {
        let incoming = edges.filter { $0.to == slug && $0.from != slug }
        let outgoing = edges.filter { $0.from == slug && $0.to != slug && $0.port != .error }
        var bridged: [Edge] = []
        for entry in incoming {
            for exit in outgoing {
                let edge = Edge(from: entry.from, port: entry.port, to: exit.to)
                if canConnect(edge) {
                    bridged.append(edge)
                }
            }
        }
        return bridged
    }

    /// Whether `edge` is legal in this Flow: distinct endpoints, a known source offering that output
    /// port, and a target that is not a trigger (DESIGN §5, D-02).
    func canConnect(_ edge: Edge) -> Bool {
        guard edge.from != edge.to else { return false }
        guard let source = action(edge.from), source.type.accepts(outputPort: edge.port) else { return false }
        guard let target = action(edge.to), target.type.hasInputPort else { return false }
        return true
    }

    /// The Flow with `edge` added, or unchanged when the same triple is already present — DESIGN §5:
    /// "duplicate edges are ignored".
    func addingEdge(_ edge: Edge) -> Flow {
        guard !edges.contains(edge) else { return self }
        var result = self
        result.edges.append(edge)
        return result
    }

    /// The Flow with duplicate edges removed, first occurrence winning and the remaining edges in
    /// their original relative order (DESIGN §5). Actions are left untouched.
    func normalized() -> Flow {
        var seen: Set<Edge> = []
        var result = self
        result.edges = edges.filter { seen.insert($0).inserted }
        return result
    }

    /// The Flow with the action `old` renamed to `new`, rewriting every edge, the Flow-return marker
    /// and every `{{ … }}` reference inside string config values (D-12, DESIGN §8).
    ///
    /// References are rewritten by ``Template/renaming(_:root:to:)``: only identifier tokens in root
    /// position whose text is `old` change, every other byte is preserved, strings without `{{` are
    /// never parsed and a string that fails to parse is left unchanged (ADR 0022 §6). Inner
    /// `map:`/`filter:` expressions are not references — their roots are elements — so they are left
    /// alone (ADR 0022 §5).
    ///
    /// Uniqueness is not checked here; call ``Slug/uniqued(against:)`` first, or let
    /// ``Flow/validate()`` report the collision. Returns `self` when no action has slug `old`.
    func renamingAction(_ old: Slug, to new: Slug) -> Flow {
        guard old != new, actions.contains(where: { $0.slug == old }) else { return self }
        var result = self
        result.actions = actions.map { action in
            var copy = action
            if copy.slug == old {
                copy.slug = new
            }
            copy.config = copy.config.mapValues { value in
                value.mappingStrings { Template.renaming($0, root: old.rawValue, to: new.rawValue) }
            }
            return copy
        }
        result.edges = edges.map { edge in
            Edge(
                from: edge.from == old ? new : edge.from,
                port: edge.port,
                to: edge.to == old ? new : edge.to
            )
        }
        if result.returnAction == old {
            result.returnAction = new
        }
        return result
    }
}
