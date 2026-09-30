// FlowStoreError — failures of the engine-table repositories (PRD §9.1).
import FlowEngine
import Foundation

/// A problem the Flow and run repositories report (PRD §9.1).
public enum FlowStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A row holds a value its Swift model cannot represent — a malformed UUID, slug, status or timestamp.
    /// Only possible when the file was edited outside Sereno; reported rather than silently skipped.
    case invalidStoredValue(table: String, column: String, value: String)

    /// ``FlowRepository/save(_:at:)`` was handed an edge naming an action the Flow does not contain.
    case edgeEndpointNotFound(Slug)

    public var description: String {
        switch self {
        case let .invalidStoredValue(table, column, value):
            "The database holds an unreadable value in \(table).\(column): “\(value)”."
        case let .edgeEndpointNotFound(slug):
            "A connection refers to “\(slug)”, which is not an action of this Flow."
        }
    }
}

/// Parsing helpers shared by the record types: each throws ``FlowStoreError/invalidStoredValue(table:column:value:)``
/// naming the column, so a corrupt row is diagnosable from the error alone.
enum StoredValue {
    static func uuid(_ text: String, _ table: String, _ column: String) throws -> UUID {
        guard let uuid = UUID(uuidString: text) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: column, value: text)
        }
        return uuid
    }

    static func slug(_ text: String, _ table: String, _ column: String) throws -> Slug {
        guard let slug = Slug(rawValue: text) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: column, value: text)
        }
        return slug
    }

    static func date(_ text: String, _ table: String, _ column: String) throws -> Date {
        guard let date = StoreTimestamp.date(from: text) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: column, value: text)
        }
        return date
    }

    static func value<T: RawRepresentable<String>>(
        _ type: T.Type,
        _ text: String,
        _ table: String,
        _ column: String
    ) throws -> T {
        guard let value = T(rawValue: text) else {
            throw FlowStoreError.invalidStoredValue(table: table, column: column, value: text)
        }
        return value
    }
}
