// UserTables+QueryDeadline — the dashboard panel query path (ADR 0031 §3): the per-query deadline and, in wave 2,
// the named parameters `:from`, `:to`, `:bucket_seconds` and `:home` (`PanelQueryParameters`, D-119, ADR 0041 §7);
// and the view-only check behind `tablesRead` for the built-in views' tables (ADR 0031 §3 note 2026-11-15).
import FlowEngine
import Foundation
import GRDB
import SQLite3

public extension UserTables {
    /// ``query(sql:arguments:limit:)`` that gives up once `deadline` has passed, measured from when the read
    /// starts: a dashboard panel fails with "took longer than N s" instead of hanging (ADR 0031 §3). A `nil`
    /// deadline is the unbounded Data tab path.
    ///
    /// - Throws: ``QueryError`` of kind ``QueryError/Kind/timedOut(_:)`` past the deadline; the connection stays
    ///   usable.
    func query(
        sql: String, arguments: [QueryArgument] = [], limit: Int = UserTables.defaultQueryLimit,
        deadline: Duration?
    ) async throws -> QueryResult {
        let limit = min(max(1, limit), Self.defaultQueryLimit)
        return try await database.read { db in
            try db.readOnly {
                try UserTables.query(sql: sql, arguments: arguments, limit: limit, deadline: deadline, db: db)
            }
        }
    }

    /// A dashboard panel's query (ADR 0031 §3 wave 2, D-119): `:from`, `:to`, `:bucket_seconds` and `:home` are
    /// bound by name from `parameters`, each only when the statement names it; any other parameter fails with
    /// `QueryError.Kind.unknownParameter`. The result's `parameterNames` says which ones it used.
    func query(
        sql: String, parameters: PanelQueryParameters, limit: Int = UserTables.defaultQueryLimit,
        deadline: Duration?
    ) async throws -> QueryResult {
        let limit = min(max(1, limit), Self.defaultQueryLimit)
        return try await database.read { db in
            try db.readOnly {
                try UserTables.query(sql: sql, parameters: parameters, limit: limit, deadline: deadline, db: db)
            }
        }
    }
}

/// A deadline for one query-mode statement, fixed when the read starts.
///
/// While the statement steps, `sqlite3_progress_handler` checks the clock every ``progressPeriod`` virtual-machine
/// instructions and interrupts once the deadline has passed; SQLite then fails the step with `SQLITE_INTERRUPT`,
/// which ``run(_:db:_:)`` turns into ``QueryError/Kind/timedOut(_:)``. The connection stays usable.
/// The values a dashboard panel's named parameters take (ADR 0031 §3 wave 2, D-119; ADR 0041 §7): `:from` and `:to`
/// as `StoreTimestamp` text, `:bucket_seconds` as an integer, `:home` as the dashboard's home id or `NULL` on an
/// All-homes dashboard (filter with `(:home IS NULL OR home_id = :home)`). Each is bound only when the statement
/// names it.
public struct PanelQueryParameters: Sendable, Hashable {
    /// Every name a panel query may use; any other parameter, `?` included, fails the panel.
    public static let names: Set<String> = [":from", ":to", ":bucket_seconds", ":home"]

    public var from: Date
    public var to: Date
    public var bucketSeconds: Int
    /// The dashboard's home; `nil` is All homes.
    public var home: HomeID?

    public init(from: Date, to: Date, bucketSeconds: Int, home: HomeID? = nil) {
        self.from = from
        self.to = to
        self.bucketSeconds = bucketSeconds
        self.home = home
    }
}

extension UserTables {
    /// The panel's named values for the parameters `statement` names, as SQLite reports them
    /// (`sqlite3_bind_parameter_name`); a `?` or any name outside ``PanelQueryParameters/names`` is refused.
    /// Values are bound, never spliced into the SQL.
    static func namedArguments(
        for statement: Statement, _ parameters: PanelQueryParameters
    ) throws -> (arguments: StatementArguments, names: Set<String>) {
        var values: [String: (any DatabaseValueConvertible)?] = [:]
        var names: Set<String> = []
        let count = sqlite3_bind_parameter_count(statement.sqliteStatement)
        for index in stride(from: Int32(1), through: count, by: 1) {
            let name = sqlite3_bind_parameter_name(statement.sqliteStatement, index).map { String(cString: $0) } ?? "?"
            guard PanelQueryParameters.names.contains(name) else {
                throw QueryError(
                    kind: .unknownParameter(name),
                    message: "Unknown parameter \(name); a panel query can use :from, :to, :bucket_seconds and :home."
                )
            }
            names.insert(name)
            values[String(name.dropFirst())] = switch name {
            case ":from": StoreTimestamp.string(from: parameters.from)
            case ":to": StoreTimestamp.string(from: parameters.to)
            // A bound NULL, not a missing value: assigning `nil` would drop the key.
            case ":home": parameters.home?.rawValue ?? DatabaseValue.null
            default: parameters.bucketSeconds
            }
        }
        return (StatementArguments(values), names)
    }
}

struct QueryDeadline: Sendable {
    /// SQLite virtual-machine instructions between two deadline checks: small enough that a 50 ms deadline is
    /// honoured within a few milliseconds, large enough that the check costs nothing measurable.
    static let progressPeriod: Int32 = 1000

    /// The deadline as asked, for the error message.
    let duration: Duration
    /// `DispatchTime` uptime, in nanoseconds, at which the statement is interrupted.
    let expiry: UInt64

    init(_ duration: Duration) {
        self.duration = duration
        expiry = DispatchTime.now().uptimeNanoseconds &+ Self.nanoseconds(duration)
    }

    var hasPassed: Bool {
        DispatchTime.now().uptimeNanoseconds >= expiry
    }

    /// Runs `body` (which steps the statement) under `deadline`, or unbounded when it is `nil`.
    ///
    /// The handler runs on this thread, inside `sqlite3_step`. It reads the expiry through a plain pointer and
    /// captures nothing, so it is a `@convention(c)` function; it is cleared before the pointer is freed.
    static func run(_ deadline: QueryDeadline?, db: Database, _ body: () throws -> Void) throws {
        guard let deadline, let connection = db.sqliteConnection else { return try body() }
        let context = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        context.initialize(to: deadline.expiry)
        sqlite3_progress_handler(connection, progressPeriod, { context in
            guard let context else { return 0 }
            return DispatchTime.now().uptimeNanoseconds >= context.load(as: UInt64.self) ? 1 : 0
        }, context)
        defer {
            sqlite3_progress_handler(connection, 0, nil, nil)
            context.deallocate()
        }
        do {
            try body()
        } catch let error as DatabaseError where error.resultCode == .SQLITE_INTERRUPT && deadline.hasPassed {
            throw QueryError(
                kind: .timedOut(deadline.duration),
                message: "The query took longer than \(seconds(deadline.duration)) s."
            )
        }
    }

    /// Whole nanoseconds in `duration`, saturating; negative durations are 0.
    static func nanoseconds(_ duration: Duration) -> UInt64 {
        let (seconds, attoseconds) = duration.components
        guard seconds >= 0 else { return 0 }
        let (whole, overflow) = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
        return overflow ? .max : whole &+ UInt64(attoseconds / 1_000_000_000)
    }

    /// `2` for two seconds, `0.05` for fifty milliseconds: the number in "took longer than N s".
    static func seconds(_ duration: Duration) -> String {
        let (seconds, attoseconds) = duration.components
        let value = Double(seconds) + Double(attoseconds) / 1e18
        return value == value.rounded() ? String(Int64(value)) : String(format: "%g", value)
    }
}

// MARK: - View-only tables

extension UserTables {
    /// Refuses a statement that names `runs`, `action_executions`, `flows`, `actions` or `homes` itself rather than
    /// reading them through the built-in views (ADR 0031 §3 note 2026-11-15, ADR 0041 §7).
    ///
    /// GRDB's region cannot tell a view's reads from the statement's own, and the SQLite authorizer is GRDB's
    /// (one per connection). So when the region reaches one of those tables, the statement is compiled once more,
    /// never run, on a private in-memory connection holding only the schema: every table as bare columns, except
    /// the view-only ones, which exist there only under other names, and the three views rebuilt over those names
    /// (`V013Homes.views(reading:)`). A statement
    /// that compiles there names none of the four; one that does not is refused, naming the table SQLite missed.
    static func checkViewOnlyTables(sql: String, tablesRead: Set<String>, db: Database) throws {
        guard !tablesRead.isDisjoint(with: viewOnlyTables) else { return }
        guard let message = try ViewOnlyCheck.compileError(of: sql, db: db) else { return }
        let missing = ViewOnlyCheck.missingTable(in: message)
        guard let missing, viewOnlyTables.contains(missing) else {
            throw QueryError(
                kind: .forbiddenTable(missing ?? "?"),
                message: "This query could not be checked against the built-in views (\(message))."
            )
        }
        throw viewOnlyError(missing)
    }
}

extension UserTables {
    /// The columns of the view-only tables that the built-in views read. Any other column of those tables (`input`,
    /// `output`, `config`, `description`, `tags`, a home's location, …, and any column added later) is never read
    /// by a view, so a region that reads one named the table itself.
    static let viewFootprint: [String: Set<String>] = [
        "runs": ["id", "flow_id", "trigger_action_id", "status", "started_at", "finished_at", "error"],
        "action_executions": ["id", "run_id", "action_id", "action_slug", "status", "started_at", "attempt"],
        "flows": ["id", "slug", "name", "enabled", "version", "created_at", "updated_at", "home_id"],
        "actions": ["id", "flow_id", "slug", "name", "type"],
        "homes": ["id", "name"],
    ]

    /// The first check on the run views' tables, from the region alone, so every path that applies
    /// ``checkTables(read:db:)`` has it (the plan path too): a read of a column outside ``viewFootprint`` is
    /// refused. A read inside the footprint, and a read of the whole table without a column (what SQLite reports
    /// for `count(*)`, through a view too), are left to ``checkViewOnlyTables(sql:tablesRead:db:)``.
    static func checkViewOnlyColumns(read region: DatabaseRegion, db: Database) throws {
        for table in viewOnlyTables where region.isModified(byEventsOfKind: .delete(tableName: table)) {
            // A region over the whole table also "reads" a column no table has.
            let wholeTable = region.isModified(byEventsOfKind: .update(tableName: table, columnNames: [" none "]))
            guard !wholeTable else { continue }
            let footprint = viewFootprint[table] ?? []
            let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_xinfo(?)", arguments: [table])
            let outside = Set(columns.map { $0.lowercased() }).subtracting(footprint)
            if !outside.isEmpty, region.isModified(byEventsOfKind: .update(tableName: table, columnNames: outside)) {
                throw viewOnlyError(table)
            }
        }
    }

    static func viewOnlyError(_ table: String) -> QueryError {
        QueryError(
            kind: .forbiddenTable(table),
            message: "\(forbiddenTableMessage.dropLast()); “\(table)” is read through "
                +
                (table == "homes" ? "the home and home_id columns of the built-in views." :
                    "builtin_flow_runs or builtin_flows.")
        )
    }
}

/// The schema-only second compile of ``UserTables/checkViewOnlyTables(sql:tablesRead:db:)``.
enum ViewOnlyCheck {
    /// The name the view-only tables take in the copy; never a `user_` table, never an engine table.
    static func renamed(_ table: String) -> String {
        "sereno_view_source_" + table
    }

    /// SQLite's message when `sql` does not compile against the copy of `db`'s schema; `nil` when it does.
    static func compileError(of sql: String, db: Database) throws -> String? {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_PRIVATECACHE
        defer { sqlite3_close_v2(handle) }
        guard sqlite3_open_v2(":memory:", &handle, flags, nil) == SQLITE_OK, let connection = handle else {
            return "the check could not open its connection"
        }
        if let failure = try build(connection, from: db) {
            return failure
        }
        var statement: OpaquePointer?
        let code = sqlite3_prepare_v2(connection, sql, -1, &statement, nil)
        sqlite3_finalize(statement)
        return code == SQLITE_OK ? nil : String(cString: sqlite3_errmsg(connection))
    }

    /// `runs` from SQLite's `no such table: main.runs`; `nil` for any other message.
    static func missingTable(in message: String) -> String? {
        let prefix = "no such table: "
        guard message.hasPrefix(prefix) else { return nil }
        let name = message.dropFirst(prefix.count)
        return String(name.split(separator: ".").last ?? name).lowercased()
    }

    /// Fills `connection` with `db`'s tables (columns only), its views, and stubs for the functions and
    /// collations `db` has beyond SQLite's own, so only table names decide whether a statement compiles.
    /// Returns SQLite's message when a step fails.
    private static func build(_ connection: OpaquePointer, from db: Database) throws -> String? {
        let viewOnly = Set(UserTables.viewOnlyTables)
        var script: [String] = []
        let tables = try String.fetchAll(db, sql: """
        SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY name
        """)
        for table in tables {
            let columns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_xinfo(?)", arguments: [table])
            let name = viewOnly.contains(table) ? renamed(table) : table
            script.append("CREATE TABLE \(quoted(name)) (\(columns.map(quoted).joined(separator: ", ")))")
        }
        let renamedSources = V013Homes.Sources(
            runs: renamed("runs"), executions: renamed("action_executions"), flows: renamed("flows"),
            actions: renamed("actions"), homes: renamed("homes")
        )
        let rebuilt = Dictionary(uniqueKeysWithValues: zip(
            V013Homes.viewNames, V013Homes.views(reading: renamedSources)
        ))
        for row in try Row.fetchAll(db, sql: "SELECT name, sql FROM sqlite_master WHERE type = 'view' ORDER BY name") {
            let name: String = row["name"]
            script.append(rebuilt[name] ?? row["sql"])
        }
        for statement in script where sqlite3_exec(connection, statement, nil, nil, nil) != SQLITE_OK {
            return String(cString: sqlite3_errmsg(connection))
        }
        try stubFunctions(connection, from: db)
        try stubCollations(connection, from: db)
        return nil
    }

    /// The functions `db` defines (Sereno's and GRDB's), as stubs that are never called: the copy only compiles.
    private static func stubFunctions(_ connection: OpaquePointer, from db: Database) throws {
        let rows = try Row.fetchAll(
            db,
            sql: "SELECT DISTINCT name, type, narg FROM pragma_function_list WHERE builtin = 0"
        )
        for row in rows {
            let name: String = row["name"]
            let arguments: Int32 = row["narg"]
            if row["type"] as String == "s" {
                sqlite3_create_function_v2(
                    connection, name, arguments, SQLITE_UTF8, nil, { context, _, _ in sqlite3_result_null(context) },
                    nil, nil, nil
                )
            } else {
                sqlite3_create_function_v2(
                    connection, name, arguments, SQLITE_UTF8, nil, nil, { _, _, _ in },
                    { context in sqlite3_result_null(context) }, nil
                )
            }
        }
    }

    /// The collations `db` has that a fresh connection lacks, as stubs that are never called.
    private static func stubCollations(_ connection: OpaquePointer, from db: Database) throws {
        let builtin: Set = ["BINARY", "NOCASE", "RTRIM"]
        for name in try String.fetchAll(db, sql: "SELECT name FROM pragma_collation_list")
            where !builtin.contains(name.uppercased())
        {
            sqlite3_create_collation_v2(connection, name, SQLITE_UTF8, nil, { _, _, _, _, _ in 0 }, nil)
        }
    }

    private static func quoted(_ identifier: String) -> String {
        "\"" + identifier.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
