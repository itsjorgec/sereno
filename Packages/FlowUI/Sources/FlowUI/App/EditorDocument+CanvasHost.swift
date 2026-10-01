// EditorDocument+CanvasHost — every canvas request as an undoable edit built from the Flow+Editing helpers
// (ADR 0027 §4, DESIGN §5, §6, D-04, D-06, D-07, D-10).

import CoreGraphics
import FlowEngine
import Foundation

extension EditorDocument: CanvasHost {
    // MARK: Selection and viewport

    /// Replaces the node selection; the edge selection clears (one selection at a time).
    public func setSelection(_ selection: Set<Slug>) {
        if selectedEdge != nil {
            selectedEdge = nil
        }
        let valid = selection.intersection(flow.usedSlugs)
        guard valid != self.selection else { return }
        self.selection = valid
    }

    /// Selects one edge of the Flow (clearing the node selection) or, with `nil`, deselects it. An edge the
    /// Flow lacks is ignored.
    public func setSelectedEdge(_ edge: Edge?) {
        if let edge {
            guard flow.edges.contains(edge) else { return }
            if !selection.isEmpty {
                selection = []
            }
        }
        guard edge != selectedEdge else { return }
        selectedEdge = edge
    }

    public func viewportChanged(_ viewport: CanvasViewport) {
        setViewport(viewport)
    }

    // MARK: Graph edits

    public func moveActions(_ positions: [Slug: Point], coalescing: Bool) {
        guard !positions.isEmpty else { return }
        update(.drag(Set(positions.keys))) { flow in
            for index in flow.actions.indices {
                if let position = positions[flow.actions[index].slug] {
                    flow.actions[index].position = position
                }
            }
        }
        if !coalescing {
            endCoalescing()
        }
    }

    public func connect(_ edge: Edge) {
        guard flow.canConnect(edge) else { return }
        commit(flow.addingEdge(edge))
    }

    public func deleteEdge(_ edge: Edge) {
        update { $0.edges.removeAll { $0 == edge } }
    }

    public func disconnectAllInputs(of slug: Slug) {
        update { $0.edges.removeAll { $0.to == slug } }
    }

    public func splice(_ slug: Slug, into edge: Edge) {
        guard let spliced = Self.splicing(slug, into: edge, in: flow) else { return }
        commit(spliced)
    }

    /// `A → C` becomes `A → B → C`: the edge's port leads into `B`, `B`'s first output leads on (DESIGN §5
    /// "Insert between"); `nil` when the edge is absent, `B` is an endpoint or `B` cannot take an input.
    static func splicing(_ slug: Slug, into edge: Edge, in flow: Flow) -> Flow? {
        guard flow.edges.contains(edge), edge.from != slug, edge.to != slug,
              let action = flow.action(slug), let outPort = action.type.outputPorts.first
        else { return nil }
        var result = flow
        result.edges.removeAll { $0 == edge }
        let incoming = Edge(from: edge.from, port: edge.port, to: slug)
        let outgoing = Edge(from: slug, port: outPort, to: edge.to)
        guard result.canConnect(incoming), result.canConnect(outgoing) else { return nil }
        return result.addingEdge(incoming).addingEdge(outgoing)
    }

    public func deleteActions(_ slugs: Set<Slug>, reconnecting: Bool) {
        guard !slugs.isEmpty else { return }
        var next = flow
        for action in flow.actions where slugs.contains(action.slug) {
            next = next.removingAction(action.slug, reconnecting: reconnecting)
        }
        commit(next)
    }

    public func duplicateActions(_ slugs: Set<Slug>) {
        let fragment = ClipboardFragment(copying: slugs, from: flow)
        guard !fragment.actions.isEmpty else { return }
        let copies = Self.duplicateFragment(fragment, taken: Set(flow.usedSlugs))
        let (next, pasted) = flow.pasting(copies, at: nil)
        commit(next)
        setSelection(Set(pasted))
    }

    /// The fragment with each slug suffixed `_copy` (DESIGN §5; `mockups/01-canvas.html` `duplicateSelection`) and
    /// made unique, references among the copies rewritten to the copies, edges among them kept.
    private static func duplicateFragment(_ fragment: ClipboardFragment, taken: Set<Slug>) -> ClipboardFragment {
        var mapping: [Slug: Slug] = [:]
        var used = taken
        for entry in fragment.actions {
            let base = Slug(rawValue: entry.slug.rawValue + "_copy") ?? entry.slug
            let fresh = base.uniqued(against: used)
            used.insert(fresh)
            mapping[entry.slug] = fresh
        }
        var result = fragment
        for index in result.actions.indices {
            result.actions[index].slug = mapping[result.actions[index].slug] ?? result.actions[index].slug
            result.actions[index].config = result.actions[index].config.mapValues {
                $0.mappingStrings { Flow.rewriting($0, mapping) }
            }
        }
        result.edges = result.edges.compactMap { edge in
            guard let from = mapping[edge.from], let to = mapping[edge.to] else { return nil }
            return Edge(from: from, port: edge.port, to: to)
        }
        return result
    }

    public func setEnabled(_ enabled: Bool, for slugs: Set<Slug>) {
        update { flow in
            for index in flow.actions.indices where slugs.contains(flow.actions[index].slug) {
                flow.actions[index].enabled = enabled
            }
        }
    }

    public func setReturnAction(_ slug: Slug?) {
        guard slug.map({ flow.action($0) != nil }) ?? true else { return }
        update { $0.returnAction = slug }
    }

    public func rename(_ slug: Slug, to name: String) {
        guard let action = flow.action(slug) else { return }
        var next = flow
        if let index = next.actions.firstIndex(where: { $0.slug == slug }) {
            next.actions[index].name = name
        }
        if Self.slugFollowsName(action) {
            let others = flow.usedSlugs.filter { $0 != slug }
            let derived = Slug.derive(from: name).uniqued(against: others)
            next = next.renamingAction(slug, to: derived)
            if selection.contains(slug) {
                selection.remove(slug)
                selection.insert(derived)
            }
        }
        commit(next, token: .name(action.id))
    }

    /// Whether the slug still auto-derives from the name — it equals the derived slug or a uniqued variant of it
    /// (`name`, `name_2`, …) — i.e. it was never edited by hand (DESIGN §5 "slug auto-derives until edited").
    static func slugFollowsName(_ action: Action) -> Bool {
        let derived = Slug.derive(from: action.name).rawValue
        let slug = action.slug.rawValue
        guard slug != derived else { return true }
        guard slug.hasPrefix(derived + "_") else { return false }
        let suffix = slug.dropFirst(derived.count + 1)
        return !suffix.isEmpty && suffix.allSatisfy(\.isNumber)
    }

    public func setNotes(_ slug: Slug, to notes: String) {
        guard let action = flow.action(slug) else { return }
        update(.notes(action.id)) { flow in
            if let index = flow.actions.firstIndex(where: { $0.slug == slug }) {
                flow.actions[index].notes = notes
            }
        }
    }

    // MARK: Adding nodes

    public func presentPalette(at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?) {
        paletteRequest = PaletteRequest(anchor: canvasPoint, source: source)
    }

    public func presentInsertPalette(on edge: Edge) {
        paletteRequest = PaletteRequest(insertOn: edge)
    }

    /// Opens the palette with no anchor: the chosen node is placed implicitly (D-10).
    public func presentPalette() {
        paletteRequest = PaletteRequest()
    }

    public func addAction(_ type: ActionType, at canvasPoint: CGPoint, connectingFrom source: CanvasPortRef?) {
        addAction(type, at: canvasPoint, connectingFrom: source, placement: .exact)
    }

    /// How a new node's position is chosen (D-10).
    public enum Placement: Sendable {
        /// At the point (a drop, a double-click, a port drag).
        case exact
        /// Near the point, cascading to the nearest free spot (tray click, palette with no anchor).
        case cascade
    }

    /// Adds a node of `type` named after the type, with a unique derived slug; selects it; auto-connects it from
    /// `source` when that edge is legal. Returns the new slug.
    @discardableResult
    public func addAction(
        _ type: ActionType,
        at canvasPoint: CGPoint,
        connectingFrom source: CanvasPortRef?,
        placement: Placement
    ) -> Slug {
        let (next, slug) = Self.adding(type, at: canvasPoint, connectingFrom: source, placement: placement, to: flow)
        commit(next)
        setSelection([slug])
        return slug
    }

    /// `flow` with a new node of `type` (see ``addAction(_:at:connectingFrom:placement:)``).
    static func adding(
        _ type: ActionType,
        at canvasPoint: CGPoint,
        connectingFrom source: CanvasPortRef?,
        placement: Placement,
        to flow: Flow
    ) -> (Flow, Slug) {
        var next = flow
        let slug = Slug.derive(from: type.label).uniqued(against: flow.usedSlugs)
        var position = FlowPlacement.position(centeredAt: canvasPoint)
        if placement == .cascade {
            position = FlowPlacement.freePosition(near: position, in: flow)
        }
        next.actions.append(Action(slug: slug, type: type, name: type.label, position: position))
        if let source {
            let edge = Edge(from: source.slug, port: source.port, to: slug)
            if next.canConnect(edge) {
                next = next.addingEdge(edge)
            }
        }
        return (next, slug)
    }

    /// The palette's choice for the current ``paletteRequest`` (then the request clears): splice into the
    /// requested edge, place at the anchor, or cascade near the visible centre (D-10). One undo entry.
    public func choosePaletteItem(_ type: ActionType) {
        let request = paletteRequest ?? PaletteRequest()
        paletteRequest = nil
        if let edge = request.insertOn {
            let midpoint = Self.midpoint(of: edge, in: flow) ?? visibleCanvasCenter
            let (added, slug) = Self.adding(type, at: midpoint, connectingFrom: nil, placement: .cascade, to: flow)
            commit(Self.splicing(slug, into: edge, in: added) ?? added)
            setSelection([slug])
        } else if let anchor = request.anchor {
            addAction(type, at: anchor, connectingFrom: request.source, placement: .exact)
        } else {
            addAction(type, at: visibleCanvasCenter, connectingFrom: request.source, placement: .cascade)
        }
    }

    static func midpoint(of edge: Edge, in flow: Flow) -> CGPoint? {
        guard let from = flow.action(edge.from), let to = flow.action(edge.to) else { return nil }
        let halfWidth = Double(DesignTokens.Metrics.nodeWidth) / 2
        let halfHeight = Double(DesignTokens.Metrics.nodeMinHeight) / 2
        return CGPoint(
            x: (from.position.x + to.position.x) / 2 + halfWidth,
            y: (from.position.y + to.position.y) / 2 + halfHeight
        )
    }

    // MARK: Commands routed through the canvas

    public func focusInspector() {
        bumpInspectorFocus()
        commands?.focusInspector()
    }

    public func runFlow(from slug: Slug?) {
        commands?.runFlow(flow.id, from: slug)
    }

    public func testAction(_ slug: Slug) {
        commands?.testAction(flow.id, slug: slug)
    }

    public func openDevice(for slug: Slug) {
        commands?.openDevice(flow.id, slug: slug)
    }

    public func copySelection(cut: Bool) {
        copy(selection, cut: cut)
    }

    public func paste(at canvasPoint: CGPoint) {
        paste(at: Optional(canvasPoint))
    }
}
