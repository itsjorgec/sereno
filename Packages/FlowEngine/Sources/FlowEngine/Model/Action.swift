// Action — one node of a Flow (PRD §6, §9.1, §10).

/// A node in a Flow: a type, a unique slug, a name, opaque JSON config and a canvas position
/// (PRD §6, §9.1 `actions`, §10).
///
/// `config` stays opaque `JSONValue` in this slice; typed per-action configuration arrives with the
/// runner. The common fields `on_error`, `retry` and `timeout_seconds` live inside `config` and are
/// surfaced through `onError` and `timeoutSeconds` (PRD §7, D-11).
public struct Action: Identifiable, Sendable, Hashable, Codable {
    /// The row identity, stable across renames (PRD §9.1).
    public var id: ActionID
    /// The identifier used by edges and by templates; unique within the Flow (DESIGN §8).
    public var slug: Slug
    /// One of the eleven types (PRD §7.3).
    public var type: ActionType
    /// The display name shown on the node (PRD §11.2).
    public var name: String
    /// The per-type configuration, plus the common `on_error` / `retry` / `timeout_seconds` keys
    /// (PRD §7, D-11).
    public var config: [String: JSONValue]
    /// The canvas position of the node (PRD §10).
    public var position: Point
    /// The optional per-node note shown in the node footer (PRD §11.2, D-08).
    public var notes: String
    /// Whether the action runs; disabled nodes draw at 50% with a dashed border (DESIGN §3).
    public var enabled: Bool

    /// Creates an action. Everything but the slug, type and name has a sensible default so the
    /// palette can drop a node with one call (DESIGN §5 "Add").
    public init(
        id: ActionID = ActionID(),
        slug: Slug,
        type: ActionType,
        name: String,
        config: [String: JSONValue] = [:],
        position: Point = .zero,
        notes: String = "",
        enabled: Bool = true
    ) {
        self.id = id
        self.slug = slug
        self.type = type
        self.name = name
        self.config = config
        self.position = position
        self.notes = notes
        self.enabled = enabled
    }

    /// The action's error policy, read from `config` (PRD §7, D-11).
    public var onError: OnErrorPolicy {
        OnErrorPolicy(config: config)
    }

    /// The action's timeout in seconds, read from `config["timeout_seconds"]`; 30 s when absent
    /// (PRD §7; `mockups/shared/sample-flow.js` `COMMON_FIELDS`).
    public var timeoutSeconds: Double {
        config["timeout_seconds"]?.doubleValue ?? Action.defaultTimeoutSeconds
    }

    /// The default `timeout_seconds` for every action (PRD §7).
    public static let defaultTimeoutSeconds: Double = 30

    /// The colour / grouping family of the action's type (DESIGN §2.4).
    public var category: ActionCategory {
        type.category
    }

    /// Whether the action starts a Run (PRD §7.1).
    public var isTrigger: Bool {
        type.isTrigger
    }
}

// MARK: - Codable

public extension Action {
    enum CodingKeys: String, CodingKey {
        case id, slug, type, name, config, position, notes, enabled
    }

    /// Decodes an action, defaulting every field the export format may omit (PRD §10).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(ActionID.self, forKey: .id) ?? ActionID(),
            slug: try container.decode(Slug.self, forKey: .slug),
            type: try container.decode(ActionType.self, forKey: .type),
            name: try container.decode(String.self, forKey: .name),
            config: try container.decodeIfPresent([String: JSONValue].self, forKey: .config) ?? [:],
            position: try container.decodeIfPresent(Point.self, forKey: .position) ?? .zero,
            notes: try container.decodeIfPresent(String.self, forKey: .notes) ?? "",
            enabled: try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        )
    }
}
