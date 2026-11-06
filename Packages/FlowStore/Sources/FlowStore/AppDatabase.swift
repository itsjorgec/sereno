// AppDatabase — the single SQLite connection Sereno opens at launch (PRD §9, §9.4; ADR 0002, ADR 0014).
import Foundation
import GRDB

/// Sereno's SQLite database: one open GRDB connection whose schema has been migrated to head (PRD §9).
///
/// Why a `struct` and not a `final class`: GRDB declares `public protocol DatabaseReader: AnyObject, Sendable`
/// (`GRDB/Core/DatabaseReader.swift`), so `any DatabaseWriter` is already a `Sendable` reference type.
/// Wrapping it in a value type therefore needs no `@unchecked Sendable` escape hatch and crosses actor
/// boundaries freely under Swift 6 strict concurrency (PRD §5.3).
public struct AppDatabase: Sendable {
    /// The GRDB connection: a `DatabasePool` (WAL) for file databases, an in-memory `DatabaseQueue` for tests
    /// and previews. Both serialize writes; a pool additionally allows reads to run in parallel (PRD §5.3).
    public let writer: any DatabaseWriter

    /// Directory under `Application Support` that holds the store (PRD §9.4).
    public static let directoryName = "Sereno"

    /// File name of the SQLite database (PRD §9.4).
    public static let fileName = "app.sqlite"

    /// How long a write waits for a competing writer before `SQLITE_BUSY` surfaces, in seconds.
    ///
    /// SQLite serializes writers; under WAL a reader never blocks a writer, so the only contention is
    /// writer-vs-writer (or a WAL checkpoint). Five seconds absorbs that without hiding a real deadlock.
    public static let busyTimeout: TimeInterval = 5

    /// Wraps an already-open connection.
    ///
    /// - Important: this does **not** migrate. Use ``open(at:)`` or ``inMemory()`` unless you have already
    ///   applied ``SchemaMigrator/migrator`` yourself; it exists for dependency injection.
    public init(writer: any DatabaseWriter) {
        self.writer = writer
    }

    /// Opens (creating if needed) the database file at `url` in WAL mode and migrates it to head (PRD §9.2, §9.4).
    ///
    /// The parent directory is created first, so a first launch on a clean machine succeeds.
    /// Writes stay inside the app container, which keeps a future sandboxed build feasible (PRD §5.4).
    public static func open(at url: URL) throws -> AppDatabase {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let pool = try DatabasePool(
            path: url.path(percentEncoded: false),
            configuration: makeConfiguration(isFileDatabase: true)
        )
        try SchemaMigrator.migrator.migrate(pool)
        return AppDatabase(writer: pool)
    }

    /// Opens a private in-memory database, migrated to head — for tests and SwiftUI previews.
    ///
    /// A `DatabaseQueue` is used rather than a pool: WAL needs a file, and an in-memory database has no
    /// concurrency to exploit. Both types satisfy `DatabaseWriter`, so callers cannot tell them apart.
    public static func inMemory() throws -> AppDatabase {
        let queue = try DatabaseQueue(configuration: makeConfiguration(isFileDatabase: false))
        try SchemaMigrator.migrator.migrate(queue)
        return AppDatabase(writer: queue)
    }

    /// `<Application Support>/Sereno/app.sqlite` — the store's canonical location (PRD §9.4).
    ///
    /// Resolved through `FileManager` rather than a hard-coded `~/Library/...` path so the same code works
    /// inside an App Sandbox container, where `Application Support` lives under the container (PRD §5.4).
    public static func defaultURL() throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return applicationSupport
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// The GRDB configuration shared by both connection kinds (PRD §5.3, §9.4).
    ///
    /// - Foreign keys are enabled, so the `ON DELETE CASCADE` rules in migration `v001` are actually enforced.
    /// - `busyMode` uses a timeout instead of the GRDB default `immediateError`.
    /// - WAL is requested only for file databases: `PRAGMA journal_mode = WAL` is a no-op (and pointless
    ///   churn) on an in-memory database, which is always `memory` journal mode.
    static func makeConfiguration(isFileDatabase: Bool) -> Configuration {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        configuration.busyMode = .timeout(busyTimeout)
        // Every connection, writer and readers alike, gets FlowStore's SQL functions (`RowListSQL.Functions`).
        configuration.prepareDatabase { db in RowListSQL.Functions.register(in: db) }
        guard isFileDatabase else { return configuration }
        configuration.journalMode = .wal
        configuration.prepareDatabase { db in
            // A pool's reader connections are read-only; journal mode cannot be set on those.
            guard db.configuration.readonly == false else { return }
            try db.execute(sql: "PRAGMA journal_mode = WAL")
        }
        return configuration
    }
}

// MARK: - Access

public extension AppDatabase {
    /// Runs read-only database work off the current actor and returns its result (PRD §5.3).
    ///
    /// On a `DatabasePool` these run in parallel with each other and with the writer; on a `DatabaseQueue`
    /// they are serialized. Either way the closure sees an isolated snapshot.
    func read<T: Sendable>(_ value: @Sendable (Database) throws -> T) async throws -> T {
        try await writer.read(value)
    }

    /// Runs database work inside a transaction, off the current actor, and returns its result (PRD §5.3).
    ///
    /// The transaction commits when the closure returns and rolls back if it throws. Writes are serialized
    /// across the whole process by GRDB, which is what makes the engine's per-Flow actors safe to run in parallel.
    func write<T: Sendable>(_ updates: @Sendable (Database) throws -> T) async throws -> T {
        try await writer.write(updates)
    }

    /// The highest migration version applied to this database (PRD §9.2).
    ///
    /// Derived from GRDB's `grdb_migrations` ledger rather than `PRAGMA user_version`, deliberately:
    /// the ledger is the only place a migration's identity is recorded, so reading it keeps one source of
    /// truth. Duplicating the number into `user_version` would let the two disagree after a partial upgrade.
    /// A fresh, unmigrated database reports `0`; a database at head reports ``FlowStore/schemaVersion``.
    func schemaVersion() async throws -> Int {
        try await read { db in
            try SchemaMigrator.appliedVersion(db)
        }
    }

    /// The Store-action user tables living in this database (PRD §9.3, DESIGN §10).
    var userTables: UserTables {
        UserTables(database: self)
    }
}
