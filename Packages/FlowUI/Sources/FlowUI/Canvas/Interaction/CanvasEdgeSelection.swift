// CanvasEdgeSelection — the selection rules shared by the canvas and the document (task 6.14e, DESIGN §4–§7):
// one selection at a time (nodes or one edge, like mockup 01), what a primary click does, what ⌫ deletes, and
// the edge's spoken / inspector label. Pure so the rules are tested on macOS.

import FlowEngine

/// What is under a primary click, reduced to what selection cares about.
public enum CanvasClickTarget: Sendable, Hashable {
    /// A node card or one of its ports.
    case node(Slug)
    /// An edge's 14 pt hit path (DESIGN §4).
    case edge(Edge)
    case empty
}

/// The selection a primary click leaves behind.
public enum CanvasClickOutcome: Sendable, Hashable {
    /// Select exactly these nodes (the edge selection, if any, clears).
    case selectNodes(Set<Slug>)
    /// Select this edge (the node selection clears).
    case selectEdge(Edge)
    /// Nothing selected.
    case clear
    /// Leave the selection as it is.
    case keep
}

/// What ⌫ / ⇧⌫ removes.
public enum CanvasDeletion: Sendable, Hashable {
    case edge(Edge)
    /// D-04: ⌫ reconnects through, ⇧⌫ leaves the gap.
    case actions(Set<Slug>, reconnecting: Bool)
    case nothing
}

public enum CanvasSelectionRules {
    /// Click selects; ⇧click adds/removes a node; a click on an edge selects that edge alone; a plain click on
    /// empty canvas deselects everything (DESIGN §5).
    public static func click(
        _ target: CanvasClickTarget,
        additive: Bool,
        selection: Set<Slug>,
        selectedEdge: Edge?
    ) -> CanvasClickOutcome {
        switch target {
        case let .node(slug):
            if additive {
                return .selectNodes(selection.symmetricDifference([slug]))
            }
            if selectedEdge != nil || !selection.contains(slug) || selection.count > 1 {
                return .selectNodes([slug])
            }
            return .keep
        case let .edge(edge):
            return edge == selectedEdge && selection.isEmpty ? .keep : .selectEdge(edge)
        case .empty:
            if additive || (selection.isEmpty && selectedEdge == nil) {
                return .keep
            }
            return .clear
        }
    }

    /// ⌫ (`reconnecting`) / ⇧⌫: the selected edge when there is one (no reconnect semantics for an edge), else
    /// the selected nodes (D-04).
    public static func deletion(selection: Set<Slug>, selectedEdge: Edge?, reconnecting: Bool) -> CanvasDeletion {
        if let selectedEdge {
            return .edge(selectedEdge)
        }
        return selection.isEmpty ? .nothing : .actions(selection, reconnecting: reconnecting)
    }

    /// Whether Edit › Delete / ⌫ has anything to remove.
    public static func canDelete(selection: Set<Slug>, selectedEdge: Edge?) -> Bool {
        deletion(selection: selection, selectedEdge: selectedEdge, reconnecting: true) != .nothing
    }

    /// The edge's endpoints by name ("Lamp", or "Check (true)" for a port other than `default`), falling back
    /// to the slug when the action is missing.
    public static func endpoints(of edge: Edge, in flow: Flow) -> (from: String, to: String) {
        let from = flow.action(edge.from)?.name ?? edge.from.rawValue
        let to = flow.action(edge.to)?.name ?? edge.to.rawValue
        return (edge.port == .default ? from : "\(from) (\(edge.port.rawValue))", to)
    }

    /// "Edge Lamp → Notify" (the inspector's title).
    public static func title(of edge: Edge, in flow: Flow) -> String {
        let names = endpoints(of: edge, in: flow)
        return "Edge \(names.from) → \(names.to)"
    }

    /// "edge from Lamp to Notify" (DESIGN §11); `selected` appends ", selected".
    public static func accessibilityLabel(of edge: Edge, in flow: Flow, selected: Bool) -> String {
        let names = endpoints(of: edge, in: flow)
        return "edge from \(names.from) to \(names.to)" + (selected ? ", selected" : "")
    }
}
