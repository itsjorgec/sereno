// Flow — a directed graph of actions (PRD §6, §9.1, §10).

import Foundation

/// A Flow: a named, versioned, directed graph of actions connected by edges (PRD §6, §9.1).
///
/// The value is the whole document — the canvas, the store and the export format all round-trip
/// through it (PRD §10). Graph queries live on ``Flow/graph``; editing operations are pure functions
/// that return a new `Flow` (DESIGN §5).
public struct Flow: Identifiable, Sendable, Hashable, Codable {
    /// The row identity, stable across renames (PRD §9.1).
    public var id: FlowID
    /// The Flow's identifier, unique among the Flows of its home (ADR 0041 §3; `idx_flows_home_slug`).
    public var slug: Slug
    /// The HomeKit home the Flow belongs to (ADR 0041 §3); `nil` while unassigned (no homes known yet, §10). A
    /// Flow's home never changes once set: moving is Duplicate to home, then delete.
    public var homeID: HomeID?
    /// The display name (PRD §6).
    public var name: String
    /// The one-line description shown in the sidebar (PRD §6, DESIGN §10).
    public var description: String
    /// Whether triggers are armed (PRD §6).
    public var enabled: Bool
    /// Bumps on every save; `flow_versions` snapshots it (PRD §6, §9.1).
    public var version: Int
    /// Free-form tags used by the sidebar filter (PRD §6, DESIGN §10).
    public var tags: [String]
    /// The nodes, in declaration order (PRD §9.1).
    public var actions: [Action]
    /// The connections between nodes (PRD §9.1).
    public var edges: [Edge]
    /// The action whose output is the Flow's return value for `send_to_flow` in `wait` mode;
    /// `nil` means "the last completed action" (PRD §7.2 A8, ADR 0006, D-06).
    public var returnAction: Slug?
    /// When the Flow row was created (PRD §9.1).
    public var createdAt: Date?
    /// When the Flow row was last saved (PRD §9.1).
    public var updatedAt: Date?

    /// Creates a Flow. A new Flow is enabled at version 1 with no actions (PRD §6).
    public init(
        id: FlowID = FlowID(),
        slug: Slug,
        name: String,
        description: String = "",
        enabled: Bool = true,
        version: Int = 1,
        tags: [String] = [],
        actions: [Action] = [],
        edges: [Edge] = [],
        returnAction: Slug? = nil,
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        homeID: HomeID? = nil
    ) {
        self.id = id
        self.slug = slug
        self.homeID = homeID
        self.name = name
        self.description = description
        self.enabled = enabled
        self.version = version
        self.tags = tags
        self.actions = actions
        self.edges = edges
        self.returnAction = returnAction
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// The precomputed adjacency view used by every graph query (PRD §6.1, DESIGN §5).
    ///
    /// Building it walks the edges once; hold on to the result when running several queries.
    public var graph: FlowGraph {
        FlowGraph(self)
    }

    /// The action with `slug`, or `nil`. Linear; use ``Flow/graph`` for repeated lookups.
    public func action(_ slug: Slug) -> Action? {
        actions.first { $0.slug == slug }
    }

    /// Every slug currently in use, for ``Slug/uniqued(against:)`` (DESIGN §8).
    public var usedSlugs: [Slug] {
        actions.map(\.slug)
    }
}

// MARK: - Codable

public extension Flow {
    enum CodingKeys: String, CodingKey {
        case id, slug, name, description, enabled, version, tags, actions, edges
        case returnAction = "return_action"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case homeID = "home_id"
    }

    /// Decodes a Flow, defaulting every field the export format may omit (PRD §10). `home_id` is written only when
    /// set (the `flow_versions` snapshot); a `sereno.flow` document never carries it (ADR 0041 §9).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decodeIfPresent(FlowID.self, forKey: .id) ?? FlowID(),
            slug: container.decode(Slug.self, forKey: .slug),
            name: container.decode(String.self, forKey: .name),
            description: container.decodeIfPresent(String.self, forKey: .description) ?? "",
            enabled: container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            version: container.decodeIfPresent(Int.self, forKey: .version) ?? 1,
            tags: container.decodeIfPresent([String].self, forKey: .tags) ?? [],
            actions: container.decodeIfPresent([Action].self, forKey: .actions) ?? [],
            edges: container.decodeIfPresent([Edge].self, forKey: .edges) ?? [],
            returnAction: container.decodeIfPresent(Slug.self, forKey: .returnAction),
            createdAt: container.decodeIfPresent(Date.self, forKey: .createdAt),
            updatedAt: container.decodeIfPresent(Date.self, forKey: .updatedAt),
            homeID: container.decodeIfPresent(HomeID.self, forKey: .homeID)
        )
    }
}
