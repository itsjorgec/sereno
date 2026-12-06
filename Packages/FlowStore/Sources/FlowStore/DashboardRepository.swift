// DashboardRepository — dashboards over SQLite at the record level (ADR 0031 §1; migration v006).
import FlowEngine
import Foundation
import GRDB

/// Reads and writes `dashboards`. Each call is one transaction; values are always bound parameters.
/// Decoding ``DashboardRecord/definition`` into the typed model happens above FlowStore.
public struct DashboardRepository: Sendable {
    /// The database the dashboards live in.
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

/// A dashboard write the repository refused before SQLite saw it.
public enum DashboardRepositoryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Another dashboard (a different `id`) already uses this slug.
    case slugTaken(String)

    public var description: String {
        switch self {
        case let .slugTaken(slug): "A dashboard with the slug “\(slug)” already exists."
        }
    }
}

/// Why ``DashboardRepository/saveFromAssistant(_:replacing:at:)`` refused a save (ADR 0044 §4).
public enum AssistantDashboardSaveError: Error, Equatable, Sendable, CustomStringConvertible {
    /// No dashboard has the slug named for replacement.
    case notFound(String)
    /// The dashboard exists but was not saved by an assistant, or was saved in the app since.
    case notAssistantDraft(String)
    /// A create named an id another dashboard already has.
    case idTaken

    public var description: String {
        switch self {
        case let .notFound(slug): "No dashboard has the slug “\(slug)”."
        case let .notAssistantDraft(slug):
            "The dashboard “\(slug)” was not created by an assistant, or was changed in the app since."
        case .idTaken: "Another dashboard already has this id."
        }
    }
}

public extension DashboardRepository {
    /// Every dashboard, by name (case-insensitively), then slug.
    func list() async throws -> [DashboardRecord] {
        try await database.read { db in
            try DashboardRecord.fetchAll(db, sql: "SELECT * FROM dashboards ORDER BY name COLLATE NOCASE, slug")
        }
    }

    /// The dashboards the Dashboards list shows for `home` (ADR 0041 §7, D-160): that home's and the All-homes ones,
    /// in ``list()`` order. Slugs stay unique across every home (a dashboard may span homes).
    func list(home: HomeID) async throws -> [DashboardRecord] {
        try await database.read { db in
            try DashboardRecord.fetchAll(db, sql: """
            SELECT * FROM dashboards WHERE home_id IS NULL OR home_id = ? ORDER BY name COLLATE NOCASE, slug
            """, arguments: [home.rawValue])
        }
    }

    /// The dashboard whose slug is `slug`, or `nil`.
    func load(slug: String) async throws -> DashboardRecord? {
        try await database.read { db in
            try DashboardRecord.fetchOne(db, sql: "SELECT * FROM dashboards WHERE slug = ?", arguments: [slug])
        }
    }

    /// Inserts or updates `record` by `id` and returns it as stored. `homeID` is written as given (the dashboard's
    /// Home setting, ADR 0041 §7; `nil` = All homes).
    ///
    /// `updatedAt` becomes `now`. An existing row keeps its stored `createdAt`; a new row keeps
    /// `record.createdAt` (so an import can carry its original date). Millisecond precision, so the result
    /// compares equal to what ``load(slug:)`` reads back.
    ///
    /// - Throws: ``DashboardRepositoryError/slugTaken(_:)`` when another dashboard has the slug; a GRDB error
    ///   when `definition` is not valid JSON.
    @discardableResult
    func save(_ record: DashboardRecord, at now: Date = Date()) async throws -> DashboardRecord {
        try await database.write { db in
            let owner = try String.fetchOne(
                db, sql: "SELECT id FROM dashboards WHERE slug = ?", arguments: [record.slug]
            )
            if let owner, owner != record.id {
                throw DashboardRepositoryError.slugTaken(record.slug)
            }
            let stored = try String.fetchOne(
                db, sql: "SELECT created_at FROM dashboards WHERE id = ?", arguments: [record.id]
            )
            var saved = record
            saved.createdAt = try stored.map { try StoredValue.date($0, "dashboards", "created_at") }
                ?? StoreTimestamp.normalized(record.createdAt)
            saved.updatedAt = StoreTimestamp.normalized(now)
            // Any save here clears `mcp_saved_at` (ADR 0044 §4): the row stops being an assistant draft.
            saved.isAssistantDraft = false
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, description, definition, created_at, updated_at, home_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET
                slug = excluded.slug, name = excluded.name, description = excluded.description,
                definition = excluded.definition, updated_at = excluded.updated_at, home_id = excluded.home_id,
                mcp_saved_at = NULL
            """, arguments: [
                saved.id, saved.slug, saved.name, saved.description, saved.definition,
                StoreTimestamp.string(from: saved.createdAt), StoreTimestamp.string(from: saved.updatedAt),
                saved.homeID?.rawValue,
            ])
            return saved
        }
    }

    /// Saves a dashboard an assistant wrote over MCP (ADR 0044 §4) and returns it as stored, in one transaction that
    /// checks and writes.
    ///
    /// - `replacing == nil` (create): `record.id` must be new and `record.slug` free; the row is inserted.
    /// - `replacing == slug`: the row with that slug must be an assistant draft (``DashboardRecord/isAssistantDraft``:
    ///   saved here and not saved anywhere else since). Its id and `created_at` are kept; `record.slug` may differ if
    ///   no other row has it.
    ///
    /// Either way `updated_at` and `mcp_saved_at` get the same text, `now` at millisecond precision.
    ///
    /// - Throws: ``AssistantDashboardSaveError`` when the target is missing or not an assistant draft, or when the id
    ///   is taken on a create; ``DashboardRepositoryError/slugTaken(_:)`` when another row has `record.slug`.
    @discardableResult
    func saveFromAssistant(
        _ record: DashboardRecord, replacing: String?, at now: Date = Date()
    ) async throws -> DashboardRecord {
        try await database.write { db in
            var saved = record
            saved.updatedAt = StoreTimestamp.normalized(now)
            saved.isAssistantDraft = true
            if let replacing {
                guard let target = try DashboardRecord.fetchOne(
                    db, sql: "SELECT * FROM dashboards WHERE slug = ?", arguments: [replacing]
                ) else { throw AssistantDashboardSaveError.notFound(replacing) }
                guard target.isAssistantDraft else { throw AssistantDashboardSaveError.notAssistantDraft(replacing) }
                saved.id = target.id
                saved.createdAt = target.createdAt
            } else {
                let taken = try Bool.fetchOne(
                    db, sql: "SELECT EXISTS (SELECT 1 FROM dashboards WHERE id = ?)", arguments: [record.id]
                ) ?? false
                guard !taken else { throw AssistantDashboardSaveError.idTaken }
                saved.createdAt = StoreTimestamp.normalized(record.createdAt)
            }
            let owner = try String.fetchOne(
                db, sql: "SELECT id FROM dashboards WHERE slug = ?", arguments: [saved.slug]
            )
            if let owner, owner != saved.id {
                throw DashboardRepositoryError.slugTaken(saved.slug)
            }
            let stamp = StoreTimestamp.string(from: saved.updatedAt)
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, description, definition, created_at, updated_at, home_id,
                mcp_saved_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET
                slug = excluded.slug, name = excluded.name, description = excluded.description,
                definition = excluded.definition, updated_at = excluded.updated_at, home_id = excluded.home_id,
                mcp_saved_at = excluded.mcp_saved_at
            """, arguments: [
                saved.id, saved.slug, saved.name, saved.description, saved.definition,
                StoreTimestamp.string(from: saved.createdAt), stamp, saved.homeID?.rawValue, stamp,
            ])
            return saved
        }
    }

    /// Deletes the dashboard whose slug is `slug`; returns whether one was deleted.
    @discardableResult
    func delete(slug: String) async throws -> Bool {
        try await database.write { db in
            try db.execute(sql: "DELETE FROM dashboards WHERE slug = ?", arguments: [slug])
            return db.changesCount > 0
        }
    }
}
