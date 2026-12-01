// FlowRecord, ActionRecord, EdgeRecord — the rows a saved Flow occupies (PRD §6, §9.1).
import FlowEngine
import Foundation
import GRDB

/// One row of `flows` (PRD §9.1, plus v002's `return_action` and v013's `home_id`). Shaped like ``Setting``: `Codable`
/// columns,
/// no hand-written SQL. Ids and timestamps are the stored text; ``FlowRepository`` converts to the model.
public struct FlowRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "flows"

    public var id: String
    public var slug: String
    public var name: String
    public var description: String?
    public var enabled: Bool
    public var version: Int
    /// ISO-8601 text (``StoreTimestamp``).
    public var createdAt: String
    /// ISO-8601 text (``StoreTimestamp``).
    public var updatedAt: String
    /// A JSON array of strings (PRD §9.1 `tags JSON`).
    public var tags: JSONValue
    /// The Flow-return marker's slug (PRD §7.2 A8, D-06); `NULL` means "the last completed action".
    public var returnAction: String?
    /// The home the Flow belongs to (v013, ADR 0041 §3); `NULL` while unassigned.
    public var homeID: String?

    enum CodingKeys: String, CodingKey {
        case id, slug, name, description, enabled, version, tags
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case returnAction = "return_action"
        case homeID = "home_id"
    }

    /// The row for `flow`, with the timestamps the repository decided on.
    public init(_ flow: Flow, createdAt: Date, updatedAt: Date) {
        id = flow.id.description
        slug = flow.slug.rawValue
        name = flow.name
        description = flow.description
        enabled = flow.enabled
        version = flow.version
        self.createdAt = StoreTimestamp.string(from: createdAt)
        self.updatedAt = StoreTimestamp.string(from: updatedAt)
        tags = .array(flow.tags.map(JSONValue.string))
        returnAction = flow.returnAction?.rawValue
        homeID = flow.homeID?.rawValue
    }
}

/// One row of `actions` (PRD §9.1). The `id` is the model's ``ActionID``, which survives a re-slug, so
/// `runs.trigger_action_id` and `action_executions.action_id` keep pointing at the same node (PRD §9.1).
public struct ActionRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "actions"

    public var id: String
    public var flowID: String
    public var slug: String
    public var type: String
    public var name: String
    public var config: JSONValue
    public var positionX: Double
    public var positionY: Double
    public var notes: String?
    public var enabled: Bool

    enum CodingKeys: String, CodingKey {
        case id, slug, type, name, config, notes, enabled
        case flowID = "flow_id"
        case positionX = "position_x"
        case positionY = "position_y"
    }

    /// The row for `action` inside the Flow `flowID`.
    public init(_ action: Action, flowID: FlowID) {
        id = action.id.description
        self.flowID = flowID.description
        slug = action.slug.rawValue
        type = action.type.rawValue
        name = action.name
        config = .object(action.config)
        positionX = action.position.x
        positionY = action.position.y
        notes = action.notes
        enabled = action.enabled
    }

    /// The model value. Throws ``FlowStoreError/invalidStoredValue(table:column:value:)`` on a corrupt row.
    public func toAction() throws -> Action {
        try Action(
            id: ActionID(uuid: StoredValue.uuid(id, Self.databaseTableName, "id")),
            slug: StoredValue.slug(slug, Self.databaseTableName, "slug"),
            type: StoredValue.value(ActionType.self, type, Self.databaseTableName, "type"),
            name: name,
            config: config.objectValue ?? [:],
            position: Point(x: positionX, y: positionY),
            notes: notes ?? "",
            enabled: enabled
        )
    }
}

/// One row of `edges` (PRD §9.1). Endpoints are action *ids*, so renaming an action never rewrites edges.
public struct EdgeRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "edges"

    /// `INTEGER PRIMARY KEY`; `nil` before insertion, when SQLite assigns the rowid.
    public var id: Int64?
    public var flowID: String
    public var fromActionID: String
    public var fromPort: String
    public var toActionID: String

    enum CodingKeys: String, CodingKey {
        case id
        case flowID = "flow_id"
        case fromActionID = "from_action_id"
        case fromPort = "from_port"
        case toActionID = "to_action_id"
    }

    /// The row for `edge`, resolving its slugs through `actionIDs`.
    ///
    /// - Throws: ``FlowStoreError/edgeEndpointNotFound(_:)`` when a slug is not in `actionIDs`.
    public init(_ edge: Edge, flowID: FlowID, actionIDs: [Slug: ActionID]) throws {
        guard let from = actionIDs[edge.from] else { throw FlowStoreError.edgeEndpointNotFound(edge.from) }
        guard let to = actionIDs[edge.to] else { throw FlowStoreError.edgeEndpointNotFound(edge.to) }
        id = nil
        self.flowID = flowID.description
        fromActionID = from.description
        fromPort = edge.port.rawValue
        toActionID = to.description
    }

    /// The model value, resolving action ids back to their current slugs through `slugs`.
    public func toEdge(slugs: [String: Slug]) throws -> Edge {
        let table = Self.databaseTableName
        guard let from = slugs[fromActionID] else {
            throw FlowStoreError.invalidStoredValue(table: table, column: "from_action_id", value: fromActionID)
        }
        guard let to = slugs[toActionID] else {
            throw FlowStoreError.invalidStoredValue(table: table, column: "to_action_id", value: toActionID)
        }
        return try Edge(from: from, port: StoredValue.value(Port.self, fromPort, table, "from_port"), to: to)
    }
}

/// One row of `flow_versions`: the whole Flow as saved, for history and undo (PRD §9.1, keep last 50).
public struct FlowVersionRecord: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "flow_versions"

    /// `INTEGER PRIMARY KEY AUTOINCREMENT`; `nil` before insertion.
    public var id: Int64?
    public var flowID: String
    /// The `Flow.version` this snapshot captured.
    public var version: Int
    /// The saved Flow in its `Codable` JSON form (the same encoding as `.flow.json`'s model, PRD §10).
    public var snapshot: JSONValue
    /// ISO-8601 text (``StoreTimestamp``).
    public var savedAt: String

    enum CodingKeys: String, CodingKey {
        case id, version, snapshot
        case flowID = "flow_id"
        case savedAt = "saved_at"
    }

    public init(id: Int64? = nil, flowID: String, version: Int, snapshot: JSONValue, savedAt: String) {
        self.id = id
        self.flowID = flowID
        self.version = version
        self.snapshot = snapshot
        self.savedAt = savedAt
    }

    /// When this version was saved.
    public var savedDate: Date? {
        StoreTimestamp.date(from: savedAt)
    }

    /// The Flow this snapshot holds.
    public func toFlow() throws -> Flow {
        try FlowSnapshot.decode(snapshot)
    }
}

/// The JSON form of a Flow used by `flow_versions.snapshot`: the model's own `Codable` encoding, keys
/// sorted, dates as ``StoreTimestamp`` text (PRD §9.1, §10).
enum FlowSnapshot {
    static func encode(_ flow: Flow) throws -> JSONValue {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(StoreTimestamp.string(from: date))
        }
        return try JSONDecoder().decode(JSONValue.self, from: encoder.encode(flow))
    }

    static func decode(_ snapshot: JSONValue) throws -> Flow {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = StoreTimestamp.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid timestamp \(text)")
            }
            return date
        }
        return try decoder.decode(Flow.self, from: Data(snapshot.description.utf8))
    }
}
