// FlowDiff — what importing a `.flow.json` over an existing Flow with the same slug would change (PRD §10 "shows a
// diff if a Flow with the same slug exists"; ADR 0029 §1).
import FlowEngine

/// The structural difference between a stored Flow and an incoming one, keyed by action slug (ids are not
/// compared: an imported Flow always carries fresh action ids). Pure and deterministic: actions and edges keep
/// the order of the Flow they come from, changed keys are sorted.
public struct FlowDiff: Sendable, Hashable {
    /// One action present in both Flows whose fields differ.
    public struct ActionChange: Sendable, Hashable {
        public var slug: Slug
        /// `type`, `name`, `position`, `notes`, `enabled` and `config.<key>` for each config key that was added,
        /// removed or changed — sorted.
        public var changedKeys: [String]

        public init(slug: Slug, changedKeys: [String]) {
            self.slug = slug
            self.changedKeys = changedKeys
        }
    }

    /// Slugs only in the incoming Flow, in its order.
    public var actionsAdded: [Slug]
    /// Slugs only in the existing Flow, in its order.
    public var actionsRemoved: [Slug]
    /// Actions in both whose fields differ, in the incoming Flow's order.
    public var actionsChanged: [ActionChange]
    /// Edges only in the incoming Flow, in its order.
    public var edgesAdded: [Edge]
    /// Edges only in the existing Flow, in its order.
    public var edgesRemoved: [Edge]
    /// Header fields that differ: `name`, `description`, `tags`, `return_action` (in that order).
    public var headerChanges: [String]

    public init(
        actionsAdded: [Slug] = [],
        actionsRemoved: [Slug] = [],
        actionsChanged: [ActionChange] = [],
        edgesAdded: [Edge] = [],
        edgesRemoved: [Edge] = [],
        headerChanges: [String] = []
    ) {
        self.actionsAdded = actionsAdded
        self.actionsRemoved = actionsRemoved
        self.actionsChanged = actionsChanged
        self.edgesAdded = edgesAdded
        self.edgesRemoved = edgesRemoved
        self.headerChanges = headerChanges
    }

    /// Nothing differs (ids, versions, `enabled` and timestamps of the Flow itself are not compared).
    public var isEmpty: Bool {
        actionsAdded.isEmpty && actionsRemoved.isEmpty && actionsChanged.isEmpty
            && edgesAdded.isEmpty && edgesRemoved.isEmpty && headerChanges.isEmpty
    }

    /// The difference from `existing` to `incoming`.
    public static func between(existing: Flow, incoming: Flow) -> FlowDiff {
        let old = Dictionary(existing.actions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(incoming.actions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let oldEdges = Set(existing.edges)
        let newEdges = Set(incoming.edges)
        return FlowDiff(
            actionsAdded: incoming.actions.map(\.slug).filter { old[$0] == nil },
            actionsRemoved: existing.actions.map(\.slug).filter { new[$0] == nil },
            actionsChanged: incoming.actions.compactMap { action in
                guard let before = old[action.slug] else { return nil }
                let keys = changedKeys(before, action)
                return keys.isEmpty ? nil : ActionChange(slug: action.slug, changedKeys: keys)
            },
            edgesAdded: incoming.edges.filter { !oldEdges.contains($0) },
            edgesRemoved: existing.edges.filter { !newEdges.contains($0) },
            headerChanges: headerChanges(existing, incoming)
        )
    }

    private static func changedKeys(_ before: Action, _ after: Action) -> [String] {
        var keys: [String] = []
        if before.type != after.type {
            keys.append("type")
        }
        if before.name != after.name {
            keys.append("name")
        }
        if before.position != after.position {
            keys.append("position")
        }
        if before.notes != after.notes {
            keys.append("notes")
        }
        if before.enabled != after.enabled {
            keys.append("enabled")
        }
        let configKeys = Set(before.config.keys).union(after.config.keys)
        keys += configKeys.filter { before.config[$0] != after.config[$0] }.map { "config.\($0)" }
        return keys.sorted()
    }

    private static func headerChanges(_ existing: Flow, _ incoming: Flow) -> [String] {
        var changes: [String] = []
        if existing.name != incoming.name {
            changes.append("name")
        }
        if existing.description != incoming.description {
            changes.append("description")
        }
        if existing.tags != incoming.tags {
            changes.append("tags")
        }
        if existing.returnAction != incoming.returnAction {
            changes.append("return_action")
        }
        return changes
    }
}
