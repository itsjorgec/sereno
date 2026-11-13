// UserTables+QueryDeadline — the dashboard panel query path (ADR 0031 §3): the per-query deadline and, in wave 2,
// the named parameters `:from`, `:to` and `:bucket_seconds` (`PanelQueryParameters`, D-119).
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

    /// A dashboard panel's query (ADR 0031 §3 wave 2, D-119): `:from`, `:to` and `:bucket_seconds` are bound by
    /// name from `parameters`, each only when the statement names it; any other parameter fails with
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
/// The values a dashboard panel's named parameters take (ADR 0031 §3 wave 2, D-119): `:from` and `:to` as
/// `StoreTimestamp` text, `:bucket_seconds` as an integer. Each is bound only when the statement names it.
public struct PanelQueryParameters: Sendable, Hashable {
    /// Every name a panel query may use; any other parameter, `?` included, fails the panel.
    public static let names: Set<String> = [":from", ":to", ":bucket_seconds"]

    public var from: Date
    public var to: Date
    public var bucketSeconds: Int

    public init(from: Date, to: Date, bucketSeconds: Int) {
        self.from = from
        self.to = to
        self.bucketSeconds = bucketSeconds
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
                    message: "Unknown parameter \(name); a panel query can use :from, :to and :bucket_seconds."
                )
            }
            names.insert(name)
            values[String(name.dropFirst())] = switch name {
            case ":from": StoreTimestamp.string(from: parameters.from)
            case ":to": StoreTimestamp.string(from: parameters.to)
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
