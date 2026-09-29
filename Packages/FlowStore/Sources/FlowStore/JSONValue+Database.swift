// JSONValue ⇄ SQLite — every `... JSON` column in PRD §9.1/§9.3 is a JSONValue on the Swift side.
import FlowEngine
import Foundation
import GRDB

/// Stores a ``JSONValue`` as SQLite `TEXT` holding compact, key-sorted JSON (PRD §9.1).
///
/// `@retroactive` because neither the type (FlowEngine) nor the protocol (GRDB) belongs to FlowStore; FlowStore
/// is the only place the two meet, so the conformance cannot conflict with anyone else's.
///
/// The text is ``JSONValue/description``, which sorts object keys, so the same event always produces the same
/// bytes — snapshots and exports stay diffable, and `CHECK (json_valid(...))` accepts it (SQLite's `json_valid`
/// accepts any RFC-8259 value, scalars included).
extension JSONValue: @retroactive SQLExpressible, @retroactive StatementBinding,
    @retroactive DatabaseValueConvertible
{
    public var databaseValue: DatabaseValue {
        description.databaseValue
    }

    public static func fromDatabaseValue(_ dbValue: DatabaseValue) -> JSONValue? {
        guard let text = String.fromDatabaseValue(dbValue) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}
