// HomeRepository — the `homes` cache (ADR 0041 §1; open questions 1 and 5; migration v013).
import FlowEngine
import Foundation
import GRDB

/// One row of `homes`: a HomeKit home as Sereno last saw it. The name is display data, never a key (two homes may
/// share a name and a home can be renamed); `id` is `HMHome.uniqueIdentifier` (ADR 0041 §1).
public struct HomeRecord: Sendable, Hashable, Identifiable {
    public var id: HomeID
    public var name: String
    /// HomeKit's primary home, or the first by name when HomeKit names none (ADR 0041 §1). Only a default.
    public var isPrimary: Bool
    /// When the home stopped appearing in HomeKit; `nil` while present (open question 5: its Flows and dashboards
    /// stay, enabled or not, and the mark clears when it returns).
    public var removedAt: Date?
    public var updatedAt: Date
    /// The home's own location for solar schedules (open question 1), both or neither; `nil` uses Settings ›
    /// General.
    public var latitude: Double?
    public var longitude: Double?

    public init(
        id: HomeID, name: String, isPrimary: Bool = false, removedAt: Date? = nil, updatedAt: Date,
        latitude: Double? = nil, longitude: Double? = nil
    ) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.removedAt = removedAt
        self.updatedAt = updatedAt
        self.latitude = latitude
        self.longitude = longitude
    }

    init(row: Row) throws {
        let table = "homes"
        try self.init(
            id: HomeID(row["id"] as String),
            name: row["name"],
            isPrimary: row["is_primary"],
            removedAt: (row["removed_at"] as String?).map { try StoredValue.date($0, table, "removed_at") },
            updatedAt: StoredValue.date(row["updated_at"], table, "updated_at"),
            latitude: row["latitude"],
            longitude: row["longitude"]
        )
    }
}

/// A home as the hub reports it, for ``HomeRepository/upsert(_:at:)``.
public struct HomeUpsert: Sendable, Hashable {
    public var id: HomeID
    public var name: String
    public var isPrimary: Bool

    public init(id: HomeID, name: String, isPrimary: Bool = false) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
    }
}

/// A home write the repository refused before SQLite saw it.
public enum HomeRepositoryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// No home has this id.
    case unknownHome(HomeID)
    /// Latitude outside −90…90 or longitude outside −180…180.
    case invalidLocation

    public var description: String {
        switch self {
        case .unknownHome: "This home is not known to Sereno."
        case .invalidLocation: "The latitude must be between −90 and 90 and the longitude between −180 and 180."
        }
    }
}

/// Reads and writes `homes`. Each call is one transaction; values are always bound. Ids and names are user data:
/// never logged here (ADR 0041 §11).
public struct HomeRepository: Sendable {
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

public extension HomeRepository {
    /// Inserts or updates each home: name, primary flag and `updated_at`; clears `removed_at` (a home in the list is
    /// present). The location is never touched. When exactly one of `homes` is primary, every other home stops being
    /// so; several flagged count as none flagged (DeviceKit's `HomeInfo.primary(of:)`), so the store never holds two
    /// primaries and ``primaryHome()`` agrees with the hub.
    func upsert(_ homes: [HomeUpsert], at now: Date = Date()) async throws {
        guard !homes.isEmpty else { return }
        let stamp = StoreTimestamp.string(from: now)
        let flagged = homes.filter(\.isPrimary)
        let primary = flagged.count == 1 ? flagged[0].id : nil
        try await database.write { db in
            if let primary {
                try db.execute(sql: "UPDATE homes SET is_primary = 0 WHERE id <> ?", arguments: [primary.rawValue])
            }
            let statement = try db.makeStatement(sql: """
            INSERT INTO homes (id, name, is_primary, removed_at, updated_at) VALUES (?, ?, ?, NULL, ?)
            ON CONFLICT (id) DO UPDATE SET
                name = excluded.name, is_primary = excluded.is_primary, removed_at = NULL,
                updated_at = excluded.updated_at
            """)
            for home in homes {
                try statement.execute(arguments: [home.id.rawValue, home.name, home.id == primary, stamp])
            }
        }
    }

    /// Marks the home `id` removed at `date` (open question 5); a home already marked keeps its first date.
    /// Returns `false` when no such home exists.
    @discardableResult
    func markRemoved(_ id: HomeID, at date: Date = Date()) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE homes SET removed_at = coalesce(removed_at, ?) WHERE id = ?",
                arguments: [StoreTimestamp.string(from: date), id.rawValue]
            )
            return db.changesCount > 0
        }
    }

    /// Marks every present home not in `present` removed at `date`: what the hub's full list of homes implies.
    /// Returns the ids newly marked.
    @discardableResult
    func markRemoved(allExcept present: Set<HomeID>, at date: Date = Date()) async throws -> Set<HomeID> {
        try await database.write { db in
            let missing = try String.fetchAll(db, sql: "SELECT id FROM homes WHERE removed_at IS NULL")
                .map(HomeID.init).filter { !present.contains($0) }
            for id in missing {
                try db.execute(
                    sql: "UPDATE homes SET removed_at = ? WHERE id = ?",
                    arguments: [StoreTimestamp.string(from: date), id.rawValue]
                )
            }
            return Set(missing)
        }
    }

    /// The homes by name (case-insensitively), then id; removed ones only when `includingRemoved`.
    func homes(includingRemoved: Bool = false) async throws -> [HomeRecord] {
        try await database.read { db in
            let filter = includingRemoved ? "" : "WHERE removed_at IS NULL"
            return try Row.fetchAll(db, sql: "SELECT * FROM homes \(filter) ORDER BY name COLLATE NOCASE, id")
                .map(HomeRecord.init(row:))
        }
    }

    /// The home `id`, removed or not, or `nil`.
    func home(_ id: HomeID) async throws -> HomeRecord? {
        try await database.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM homes WHERE id = ?", arguments: [id.rawValue])
                .map(HomeRecord.init(row:))
        }
    }

    /// The primary home among the present ones: the one marked primary, else the first by name (ADR 0041 §1);
    /// `nil` with no present home.
    func primaryHome() async throws -> HomeRecord? {
        try await database.read { db in
            try Row.fetchOne(db, sql: """
            SELECT * FROM homes WHERE removed_at IS NULL ORDER BY is_primary DESC, name COLLATE NOCASE, id LIMIT 1
            """).map(HomeRecord.init(row:))
        }
    }

    /// The home's own location (open question 1), or `nil` when it has none or is unknown.
    func location(of id: HomeID) async throws -> (latitude: Double, longitude: Double)? {
        guard let home = try await home(id), let latitude = home.latitude, let longitude = home.longitude else {
            return nil
        }
        return (latitude, longitude)
    }

    /// The coordinates a solar schedule of a Flow in `home` uses: the home's own location, else Settings › General
    /// (`AppDatabase.location()`); `nil` when neither is set. A Flow with no home uses Settings › General.
    func effectiveLocation(of home: HomeID?) async throws -> (latitude: Double, longitude: Double)? {
        if let home, let own = try await location(of: home) {
            return own
        }
        return try await database.location()
    }

    /// Stores the home's own location, or clears it with `nil`.
    ///
    /// - Throws: ``HomeRepositoryError/invalidLocation`` out of range, ``HomeRepositoryError/unknownHome(_:)``.
    func setLocation(of id: HomeID, _ location: (latitude: Double, longitude: Double)?) async throws {
        if let location,
           !(-90 ... 90).contains(location.latitude) || !(-180 ... 180).contains(location.longitude)
        {
            throw HomeRepositoryError.invalidLocation
        }
        try await database.write { db in
            try db.execute(
                sql: "UPDATE homes SET latitude = ?, longitude = ? WHERE id = ?",
                arguments: [location?.latitude, location?.longitude, id.rawValue]
            )
            guard db.changesCount > 0 else { throw HomeRepositoryError.unknownHome(id) }
        }
    }
}
