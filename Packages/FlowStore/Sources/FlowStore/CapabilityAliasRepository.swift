// CapabilityAliasRepository — custom capability aliases over SQLite (ADR 0037 §5; migration v011).
import Foundation
import GRDB

/// Reads and writes `capability_aliases`. Each call is one transaction; values are always bound parameters.
/// Meaning (kinds, Treat as, validation) lives in DeviceKit and FlowFormat; the store keeps the rows.
public struct CapabilityAliasRepository: Sendable {
    /// The database the aliases live in.
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

/// An alias write the repository refused before SQLite saw it.
public enum CapabilityAliasRepositoryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Another characteristic already has this name (compared ignoring case).
    case nameTaken(String)

    public var description: String {
        switch self {
        case let .nameTaken(name): "Another custom capability is already named “\(name)”."
        }
    }
}

public extension CapabilityAliasRepository {
    /// Every alias, by name (case-insensitively), then characteristic.
    func list() async throws -> [CapabilityAliasRecord] {
        try await database.read { db in
            try CapabilityAliasRecord.fetchAll(
                db, sql: "SELECT * FROM capability_aliases ORDER BY name COLLATE NOCASE, characteristic"
            )
        }
    }

    /// The alias of `characteristic` (any case), or `nil`.
    func load(characteristic: String) async throws -> CapabilityAliasRecord? {
        try await database.read { db in
            try CapabilityAliasRecord.fetchOne(
                db, sql: "SELECT * FROM capability_aliases WHERE characteristic = ?",
                arguments: [characteristic.uppercased()]
            )
        }
    }

    /// Inserts or updates `record` by characteristic (upper-cased) and returns it as stored.
    ///
    /// `updatedAt` becomes `now`. An existing row keeps its stored `createdAt`; a new row keeps
    /// `record.createdAt`. Millisecond precision, so the result equals what ``load(characteristic:)`` reads.
    ///
    /// - Throws: ``CapabilityAliasRepositoryError/nameTaken(_:)`` when another characteristic has the name.
    @discardableResult
    func upsert(_ record: CapabilityAliasRecord, at now: Date = Date()) async throws -> CapabilityAliasRecord {
        try await database.write { db in
            try Self.save(record, now: now, replacing: false, in: db)
        }
    }

    /// Deletes the alias of `characteristic` (any case); returns whether one was deleted.
    @discardableResult
    func remove(characteristic: String) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "DELETE FROM capability_aliases WHERE characteristic = ?", arguments: [characteristic.uppercased()]
            )
            return db.changesCount > 0
        }
    }

    /// Replaces the whole table with `records` in one transaction (restore from a backup). Every row keeps its
    /// own `createdAt` and `updatedAt`; nothing is stored when any name clashes.
    ///
    /// - Throws: ``CapabilityAliasRepositoryError/nameTaken(_:)``.
    @discardableResult
    func replaceAll(with records: [CapabilityAliasRecord]) async throws -> [CapabilityAliasRecord] {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM capability_aliases")
            return try records.map { try Self.save($0, now: nil, replacing: true, in: db) }
        }
    }
}

private extension CapabilityAliasRepository {
    /// One row write. `now == nil` keeps `record.updatedAt` (restore); otherwise `updatedAt` is `now` and an
    /// existing row's `createdAt` wins.
    static func save(
        _ record: CapabilityAliasRecord, now: Date?, replacing: Bool, in db: Database
    ) throws -> CapabilityAliasRecord {
        var saved = record
        saved.characteristic = record.characteristic.uppercased()
        let clash = try String.fetchOne(
            db,
            sql: "SELECT characteristic FROM capability_aliases WHERE name = ? COLLATE NOCASE AND characteristic <> ?",
            arguments: [saved.name, saved.characteristic]
        )
        if clash != nil {
            throw CapabilityAliasRepositoryError.nameTaken(saved.name)
        }
        if replacing == false {
            let stored = try String.fetchOne(
                db, sql: "SELECT created_at FROM capability_aliases WHERE characteristic = ?",
                arguments: [saved.characteristic]
            )
            saved.createdAt = try stored.map { try StoredValue.date($0, "capability_aliases", "created_at") }
                ?? StoreTimestamp.normalized(record.createdAt)
        } else {
            saved.createdAt = StoreTimestamp.normalized(record.createdAt)
        }
        saved.updatedAt = StoreTimestamp.normalized(now ?? record.updatedAt)
        try db.execute(sql: """
        INSERT INTO capability_aliases (
            characteristic, name, unit, kind, number_min, number_max, number_step, list_values, treat_as,
            writable, hidden, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (characteristic) DO UPDATE SET
            name = excluded.name, unit = excluded.unit, kind = excluded.kind,
            number_min = excluded.number_min, number_max = excluded.number_max, number_step = excluded.number_step,
            list_values = excluded.list_values, treat_as = excluded.treat_as,
            writable = excluded.writable, hidden = excluded.hidden, updated_at = excluded.updated_at
        """, arguments: [
            saved.characteristic, saved.name, saved.unit, saved.kind.rawValue,
            saved.numberMin, saved.numberMax, saved.numberStep, saved.listValues, saved.treatAs,
            saved.writable ? 1 : 0, saved.hidden ? 1 : 0,
            StoreTimestamp.string(from: saved.createdAt), StoreTimestamp.string(from: saved.updatedAt),
        ])
        return saved
    }
}
