// FlowID — the stable identity of a Flow row (PRD §9.1 `flows.id`).

import Foundation

/// The database identity of a Flow, independent of its renamable slug (PRD §9.1).
///
/// Encodes as the UUID string so snapshots and exports stay readable (PRD §9.1, §10).
public struct FlowID: Sendable, Hashable, Codable, CustomStringConvertible {
    /// The underlying identifier.
    public let uuid: UUID

    /// Creates a fresh identity.
    public init() {
        uuid = UUID()
    }

    /// Wraps an existing identifier, for rows read back from SQLite or from an import.
    public init(uuid: UUID) {
        self.uuid = uuid
    }

    public var description: String {
        uuid.uuidString
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let uuid = UUID(uuidString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid UUID \"\(text)\"")
        }
        self.uuid = uuid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(uuid.uuidString)
    }
}
