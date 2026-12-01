// HomeID — the stable identity of a home (ADR 0041 §1).

import Foundation

/// A home's stable id: HomeKit's home identifier as a string. The home's name is display data, never a key.
///
/// Encodes as the bare string.
public struct HomeID: Sendable, Hashable, Codable, Comparable, CustomStringConvertible {
    /// The underlying identifier.
    public let rawValue: String

    /// Wraps an identifier read from HomeKit, SQLite or a test.
    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String {
        rawValue
    }

    public static func < (lhs: HomeID, rhs: HomeID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
