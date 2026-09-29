// Edge — a directed connection between two actions (PRD §6, §9.1, §10).

/// A directed connection `from` an output `port` of one action `to` another action's input
/// (PRD §6, §10).
///
/// The triple is the edge's identity: DESIGN §5 says duplicate edges are ignored, so the model
/// carries no separate edge id (unlike the mockup fixture, which needs one for DOM keys).
public struct Edge: Sendable, Hashable, Codable {
    /// The slug of the source action.
    public var from: Slug
    /// The output port of the source action the edge leaves from (PRD §7.2 A3, D-02).
    public var port: Port
    /// The slug of the target action.
    public var to: Slug

    /// Creates an edge; `port` defaults to the single `default` output every type but `condition` has.
    public init(from: Slug, port: Port = .default, to: Slug) {
        self.from = from
        self.port = port
        self.to = to
    }
}

// MARK: - Codable

public extension Edge {
    enum CodingKeys: String, CodingKey {
        case from, port, to
    }

    /// Decodes an edge, defaulting `port` to `default` as the export format allows (PRD §10).
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            from: try container.decode(Slug.self, forKey: .from),
            port: try container.decodeIfPresent(Port.self, forKey: .port) ?? .default,
            to: try container.decode(Slug.self, forKey: .to)
        )
    }
}
