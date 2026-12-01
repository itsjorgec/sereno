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
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, description, definition, created_at, updated_at, home_id)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET
                slug = excluded.slug, name = excluded.name, description = excluded.description,
                definition = excluded.definition, updated_at = excluded.updated_at, home_id = excluded.home_id
            """, arguments: [
                saved.id, saved.slug, saved.name, saved.description, saved.definition,
                StoreTimestamp.string(from: saved.createdAt), StoreTimestamp.string(from: saved.updatedAt),
                saved.homeID?.rawValue,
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
