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
    /// The Flow's identifier, unique across Flows (PRD §9.1 `flows.slug UNIQUE`).
    public var slug: Slug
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
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.slug = slug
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
    }

    /// Decodes a Flow, defaulting every field the export format may omit (PRD §10).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(FlowID.self, forKey: .id) ?? FlowID(),
            slug: try container.decode(Slug.self, forKey: .slug),
            name: try container.decode(String.self, forKey: .name),
            description: try container.decodeIfPresent(String.self, forKey: .description) ?? "",
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
            version: try container.decodeIfPresent(Int.self, forKey: .version) ?? 1,
            tags: try container.decodeIfPresent([String].self, forKey: .tags) ?? [],
            actions: try container.decodeIfPresent([Action].self, forKey: .actions) ?? [],
            edges: try container.decodeIfPresent([Edge].self, forKey: .edges) ?? [],
            returnAction: try container.decodeIfPresent(Slug.self, forKey: .returnAction),
            createdAt: try container.decodeIfPresent(Date.self, forKey: .createdAt),
            updatedAt: try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        )
    }
}
