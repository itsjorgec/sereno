// SQLIdentifier — the one place user-supplied table and column names become SQL (PRD §9.3, §5.4).
import GRDB

/// A table or column name that came from user input and has been proved safe to splice into SQL.
///
/// SQLite has no bind parameter for an identifier: a user table's name and its generated columns *must* be
/// written into the DDL as text. This type is the only way FlowStore does that. The value is validated against
/// `^[a-z][a-z0-9_]*$` at construction, so it cannot contain a quote, a semicolon, a comment marker, whitespace
/// or any non-ASCII character, and ``quoted`` then double-quotes it. Row *values* are always bound parameters
/// and never go through here.
public struct SQLIdentifier: Sendable, Hashable, CustomStringConvertible {
    /// The validated identifier, exactly as the user typed it.
    public let rawValue: String

    private static let leadingCharacters = Set("abcdefghijklmnopqrstuvwxyz")
    private static let trailingCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789_")

    /// The separator the generated index names join their parts with (`idx_user_a__b_c`). A name a user chooses
    /// never contains it, so two different (table, column) pairs cannot produce the same index name.
    static let compositeSeparator = "__"

    /// Validates `rawValue` against `^[a-z][a-z0-9_]*$` with no `__` inside.
    ///
    /// - Throws: ``UserTableError/invalidIdentifier(_:)`` before any SQL is built or run.
    public init(_ rawValue: String) throws {
        guard Self.isValid(rawValue) else { throw UserTableError.invalidIdentifier(rawValue) }
        self.rawValue = rawValue
    }

    /// A name the store builds itself from validated parts (an index name): the same characters, but `__` is
    /// allowed because it is the separator between the parts.
    init(composite rawValue: String) throws {
        guard Self.hasValidCharacters(rawValue) else { throw UserTableError.invalidIdentifier(rawValue) }
        self.rawValue = rawValue
    }

    /// Whether `candidate` matches `^[a-z][a-z0-9_]*$` — lower-case ASCII start, then letters, digits and `_` —
    /// and has no `__`, which separates the parts of a generated index name (``compositeSeparator``).
    ///
    /// Lower case only, on purpose: SQLite identifiers are case-insensitive, so accepting `Readings` and
    /// `readings` would let two names collide in the database while looking distinct in the UI.
    public static func isValid(_ candidate: String) -> Bool {
        hasValidCharacters(candidate) && !candidate.contains(compositeSeparator)
    }

    private static func hasValidCharacters(_ candidate: String) -> Bool {
        guard let first = candidate.first, leadingCharacters.contains(first) else { return false }
        return candidate.dropFirst().allSatisfy(trailingCharacters.contains)
    }

    /// The identifier double-quoted for use in SQL, e.g. `readings` → `"readings"`.
    public var quoted: String {
        "\"\(rawValue)\""
    }

    public var description: String {
        rawValue
    }
}

/// Failures the Store-action table API reports before it touches the database (PRD §9.3).
public enum UserTableError: Error, Equatable, Sendable, CustomStringConvertible {
    /// A table or column name that is not `^[a-z][a-z0-9_]*$`.
    case invalidIdentifier(String)

    /// A declared column name that collides with one of the four columns every user table already has.
    case reservedColumnName(String)

    /// `promoteColumn` or `createTable` was asked for a column that the table already has.
    case columnAlreadyExists(table: String, column: String)

    /// A column of type ``ColumnType/json`` cannot be promoted: by definition it stays nested in `data`.
    case jsonColumnCannotBePromoted(String)

    /// `insert` was handed a JSON value that is not an object, so it has no columns to store.
    case rowIsNotAnObject(String)

    /// The named user table does not exist.
    case tableNotFound(String)

    /// An upsert key field is not a generated column of the table, so no `UNIQUE` index can cover it.
    case keyFieldNotAColumn(table: String, field: String)

    /// An upsert row has no value (or `null`) for a key field; SQLite treats `NULL`s as distinct, so the row
    /// could never match an existing one.
    case missingKeyValue(String)

    /// The table already holds rows sharing a value of the key fields, so the `UNIQUE` index cannot be built.
    case duplicateKeyValues(table: String, fields: [String])

    public var description: String {
        switch self {
        case let .invalidIdentifier(name):
            "“\(name)” is not a valid name. Use lower-case letters, digits and underscores, starting with a letter."
        case let .reservedColumnName(name):
            "“\(name)” is reserved: every table already has id, data, created_at and updated_at."
        case let .columnAlreadyExists(table, column):
            "Table “\(table)” already has a column named “\(column)”."
        case let .jsonColumnCannotBePromoted(name):
            "“\(name)” is declared as JSON, which stays nested in data and has no column to promote."
        case let .rowIsNotAnObject(type):
            "A stored row must be a JSON object; got \(type)."
        case let .tableNotFound(name):
            "There is no table named “\(name)”."
        case let .keyFieldNotAColumn(table, field):
            "“\(field)” is not a column of table “\(table)”; only columns can be upsert keys."
        case let .missingKeyValue(field):
            "The row has no value for the key field “\(field)”."
        case let .duplicateKeyValues(table, fields):
            "Table “\(table)” already has rows sharing the same \(fields.joined(separator: ", ")); remove them first."
        }
    }
}
