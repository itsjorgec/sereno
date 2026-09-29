// Setting — one row of `settings(key, value JSON)` (PRD §9.1).
import FlowEngine
import GRDB

/// A single app preference: `settings(key, value JSON)` (PRD §9.1).
///
/// This is the reference shape for engine records (ADR 0014 spike (e)): a plain `Codable` struct with
/// `FetchableRecord` + `PersistableRecord`, no hand-written SQL, and a ``JSONValue`` property that round-trips
/// through the column because FlowStore teaches GRDB how to store one (`JSONValue+Database.swift`).
///
/// ```swift
/// try await database.write { db in
///     try Setting(key: "retention.days", value: 30).save(db)
/// }
/// let retention = try await database.read { db in
///     try Setting.fetchOne(db, key: "retention.days")
/// }
/// ```
public struct Setting: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    /// PRD §9.1 names this table `settings`; GRDB would otherwise derive `setting` from the type name.
    public static let databaseTableName = "settings"

    /// The preference's key, e.g. `retention.days`. Primary key.
    public var key: String

    /// The preference's value as JSON. Any ``JSONValue`` is valid, including a bare scalar.
    public var value: JSONValue

    /// Creates a setting.
    public init(key: String, value: JSONValue) {
        self.key = key
        self.value = value
    }
}
