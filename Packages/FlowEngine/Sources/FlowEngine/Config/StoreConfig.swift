// StoreConfig — the typed config of the Store action (PRD §7.2 A6, §9.3).

/// A6 Store: writes a row to a local SQLite user table, created on first write (PRD §7.2 A6; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.store`).
public struct StoreConfig: ActionConfig {
    /// How the row is written (PRD §7.2 A6 `mode`).
    public enum Mode: String, CaseIterable, Sendable, Hashable {
        /// Always a new row.
        case insert
        /// Replace the row whose `key_fields` match, or insert.
        case upsert
    }

    public static let actionType = ActionType.store

    /// The table name, a slug `[a-z][a-z0-9_]*` (PRD §7.2 A6 "name slug").
    public var table: String
    /// The row: an object whose strings may be templates, or a whole-value template such as
    /// `{{ build_reading }}` that must render to an object (PRD §7.2 A6, ADR 0022 §2).
    public var row: JSONValue
    /// The write mode; `insert` when absent (mockup default).
    public var mode: Mode
    /// The top-level row fields that identify a row for `upsert`; empty for `insert`.
    public var keyFields: [String]

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "table": ShapeLeaf.string,
        "row_id": ShapeLeaf.number,
        "inserted_at": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        table = reader.string("table", required: true) ?? ""
        if !table.isEmpty, Slug(rawValue: table) == nil {
            reader.report(
                "table",
                "expected a lower-case name such as living_room_readings ([a-z][a-z0-9_]*), got "
                    + JSONValue.quote(table) + "."
            )
        }
        row = reader.required("row") ?? .null
        if !row.isNull, row.objectValue == nil, !TemplateField.isTemplate(row) {
            reader.reportType("row", expected: "an object or a {{ template }}", got: row)
        }
        mode = reader.choice("mode", default: .insert)
        keyFields = []
        if mode == .upsert {
            _ = reader.required("key_fields")
            reader.rejectEmptyList("key_fields", noun: "key field")
            keyFields = reader.stringList("key_fields") ?? []
        }
    }
}
