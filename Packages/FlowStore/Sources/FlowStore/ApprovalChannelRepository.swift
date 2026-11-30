// ApprovalChannelRepository — Settings › Approval channels over SQLite (ADR 0040 §4, §6; migration v012).
import FlowEngine
import Foundation
import GRDB

/// Reads and writes `approval_channels`. Each call is one transaction; values are always bound parameters.
///
/// The built-in `mac` channel (``ApprovalChannelRecord/macChannelID``) is seeded by v012 and cannot be deleted or
/// have its slug or kind changed; no second `mac` channel can be created. A channel's `config` names credentials
/// by name only (ADR 0019); what each kind reads from it is FlowServices' business.
public struct ApprovalChannelRepository: Sendable {
    /// The database the channels live in.
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

/// A channel write the repository refused before SQLite saw it.
public enum ApprovalChannelRepositoryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The slug is not lower-case letters, digits, `_` and `-` (``ApprovalChannelRecord/isValidSlug(_:)``).
    case invalidSlug(String)
    /// Another channel already has this slug.
    case slugTaken(String)
    /// `config` is not a JSON object.
    case configNotObject
    /// The built-in `mac` channel cannot be deleted, re-slugged or re-kinded, and there is only one.
    case builtInChannel

    public var description: String {
        switch self {
        case let .invalidSlug(slug):
            "“\(slug)” is not a channel slug: use lower-case letters, digits, “_” and “-”."
        case let .slugTaken(slug): "Another approval channel already uses the slug “\(slug)”."
        case .configNotObject: "An approval channel's settings must be a JSON object."
        case .builtInChannel: "This Mac's channel is built in and cannot be removed or changed that way."
        }
    }
}

public extension ApprovalChannelRepository {
    /// Every channel: the built-in `mac` channel first, then by name (case-insensitively), then slug.
    func list() async throws -> [ApprovalChannelRecord] {
        try await database.read { db in
            try Self.fetchAll(db, where: nil)
        }
    }

    /// The channel with `id`, or `nil`.
    func channel(id: UUID) async throws -> ApprovalChannelRecord? {
        try await database.read { db in
            try Self.fetchAll(db, where: ("id = ?", [id.uuidString])).first
        }
    }

    /// The channel whose slug is `slug` (an Approval's `channel` key), or `nil`.
    func channel(slug: String) async throws -> ApprovalChannelRecord? {
        try await database.read { db in
            try Self.fetchAll(db, where: ("slug = ?", [slug])).first
        }
    }

    /// Whether an enabled channel of a remote kind (`slack`, `discord`, `teams`) exists: the approvals listener
    /// runs only then (ADR 0040 §5).
    func hasEnabledRemoteChannel() async throws -> Bool {
        try await database.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM approval_channels WHERE enabled = 1 AND kind <> 'mac')"
            ) ?? false
        }
    }

    /// Inserts or updates `record` by id and returns it as stored. `updatedAt` becomes `now`; an existing row
    /// keeps its stored `createdAt`.
    ///
    /// - Throws: ``ApprovalChannelRepositoryError``.
    @discardableResult
    func save(_ record: ApprovalChannelRecord, at now: Date = Date()) async throws -> ApprovalChannelRecord {
        try await database.write { db in
            try Self.save(record, now: now, db: db)
        }
    }

    /// Deletes the channel with `id`; returns whether one was deleted. Pending approvals that went to it are
    /// not touched (FlowServices cancels them first).
    ///
    /// - Throws: ``ApprovalChannelRepositoryError/builtInChannel`` for the `mac` channel.
    @discardableResult
    func delete(id: UUID) async throws -> Bool {
        guard id != ApprovalChannelRecord.macChannelID else { throw ApprovalChannelRepositoryError.builtInChannel }
        return try await database.write { db in
            try db.execute(sql: "DELETE FROM approval_channels WHERE id = ?", arguments: [id.uuidString])
            return db.changesCount > 0
        }
    }

    /// Replaces every channel with `records` in one transaction: the restore path of a backup (format version 4,
    /// ADR 0040 §6). Rows keep their own ids and timestamps. The built-in `mac` channel is kept (its stored row
    /// when `records` has none of kind `mac`, else the restored `mac` row under the fixed id). `pending_approvals`
    /// is never touched. Nothing is stored when any record is refused.
    ///
    /// - Throws: ``ApprovalChannelRepositoryError``.
    @discardableResult
    func replaceAll(with records: [ApprovalChannelRecord]) async throws -> [ApprovalChannelRecord] {
        try await database.write { db in
            try db.execute(
                sql: "DELETE FROM approval_channels WHERE id <> ?",
                arguments: [ApprovalChannelRecord.macChannelID.uuidString]
            )
            for var record in records {
                if record.kind == .mac {
                    record.id = ApprovalChannelRecord.macChannelID
                    record.slug = ApprovalChannelRecord.macChannelSlug
                }
                try Self.write(record, preserveCreatedAt: false, db: db)
            }
            return try Self.fetchAll(db, where: nil)
        }
    }
}

private extension ApprovalChannelRepository {
    static let columns = "id, slug, kind, name, enabled, config, created_at, updated_at"
    static let table = "approval_channels"

    static func fetchAll(
        _ db: Database, where condition: (sql: String, arguments: StatementArguments)?
    ) throws -> [ApprovalChannelRecord] {
        let filter = condition.map { "WHERE \($0.sql)" } ?? ""
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT \(columns) FROM approval_channels \(filter)
            ORDER BY kind <> 'mac', name COLLATE NOCASE, slug
            """,
            arguments: condition?.arguments ?? []
        )
        return try rows.map(record(from:))
    }

    static func record(from row: Row) throws -> ApprovalChannelRecord {
        let config: JSONValue = row["config"] ?? .object([:])
        return try ApprovalChannelRecord(
            id: StoredValue.uuid(row["id"], table, "id"),
            slug: row["slug"],
            kind: StoredValue.value(ApprovalChannelRecord.Kind.self, row["kind"], table, "kind"),
            name: row["name"],
            enabled: row["enabled"],
            config: config,
            createdAt: StoredValue.date(row["created_at"], table, "created_at"),
            updatedAt: StoredValue.date(row["updated_at"], table, "updated_at")
        )
    }

    static func save(_ record: ApprovalChannelRecord, now: Date, db: Database) throws -> ApprovalChannelRecord {
        var saved = record
        saved.updatedAt = StoreTimestamp.normalized(now)
        return try write(saved, preserveCreatedAt: true, db: db)
    }

    /// Validates and upserts one row. `preserveCreatedAt` keeps an existing row's `created_at`.
    @discardableResult
    static func write(
        _ record: ApprovalChannelRecord, preserveCreatedAt: Bool, db: Database
    ) throws -> ApprovalChannelRecord {
        guard ApprovalChannelRecord.isValidSlug(record.slug) else {
            throw ApprovalChannelRepositoryError.invalidSlug(record.slug)
        }
        guard record.config.objectValue != nil else { throw ApprovalChannelRepositoryError.configNotObject }
        if record.isBuiltIn {
            guard record.kind == .mac, record.slug == ApprovalChannelRecord.macChannelSlug else {
                throw ApprovalChannelRepositoryError.builtInChannel
            }
        } else if record.kind == .mac {
            throw ApprovalChannelRepositoryError.builtInChannel
        }
        let clash = try String.fetchOne(
            db, sql: "SELECT id FROM approval_channels WHERE slug = ? AND id <> ?",
            arguments: [record.slug, record.id.uuidString]
        )
        if clash != nil {
            throw ApprovalChannelRepositoryError.slugTaken(record.slug)
        }
        var saved = record
        if preserveCreatedAt, let stored = try String.fetchOne(
            db, sql: "SELECT created_at FROM approval_channels WHERE id = ?", arguments: [record.id.uuidString]
        ) {
            saved.createdAt = try StoredValue.date(stored, table, "created_at")
        }
        try db.execute(sql: """
        INSERT INTO approval_channels (\(columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET
            slug = excluded.slug, kind = excluded.kind, name = excluded.name, enabled = excluded.enabled,
            config = excluded.config, created_at = excluded.created_at, updated_at = excluded.updated_at
        """, arguments: [
            saved.id.uuidString, saved.slug, saved.kind.rawValue, saved.name, saved.enabled ? 1 : 0, saved.config,
            StoreTimestamp.string(from: saved.createdAt), StoreTimestamp.string(from: saved.updatedAt),
        ])
        return saved
    }
}
