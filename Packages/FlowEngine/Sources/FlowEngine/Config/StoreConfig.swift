// StoreConfig — the typed config of the Store action (PRD §7.2 A6, §9.3).

/// A6 Store: writes a row to a local SQLite user table, created on first write (PRD §7.2 A6; field kinds from
/// `mockups/shared/sample-flow.js` `ACTION_TYPES.store`), or one row per element of `each` (ADR 0033 §4).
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
    /// One `{{ expression }}` that renders to an array; when set, `row` is written once per element with `item`
    /// bound to the element, all in one transaction (ADR 0033 §4). `nil` writes one row, as before. It applies to
    /// both modes: an `upsert` matches each element's row on `key_fields`, a later element winning.
    public var each: TemplateField?

    /// The root `row` sees bound to the current element when `each` is set: the name `map:`/`filter:` bind
    /// (ADR 0033 §4, ADR 0022 §5). The row also sees the whole Flow context; `item` wins over anything of that name.
    public static let eachElementRoot = "item"
    /// The most elements one `each` may write; more is `each_too_long` and nothing is written (ADR 0033 §4).
    public static let eachLimit = 1000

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

    /// The output when `each` is set (ADR 0033 §4): `row_id` and `inserted_at` are the last row's (both `null`
    /// for an empty array), `row_ids` every written id in element order, `count` their number. For the
    /// config-aware `declaredOutputShape(for:)`; the static shape above stays the one without `each`.
    public static let eachOutputShape: JSONValue = [
        "table": ShapeLeaf.string,
        "row_id": ShapeLeaf.number,
        "inserted_at": ShapeLeaf.string,
        "row_ids": [ShapeLeaf.number],
        "count": ShapeLeaf.number,
    ]

    /// ``eachOutputShape`` when the config has an `each`, else the static shape (ADR 0033 §3, §4). Reads the raw
    /// key leniently, as `DeviceActionConfig` does, so a config being edited (no table yet, say) already gets the
    /// shape its `each` implies.
    public static func declaredOutputShape(for config: [String: JSONValue]) -> JSONValue {
        hasEach(config) ? eachOutputShape : declaredOutputShape
    }

    /// Whether `config` sets `each` to a string holding a `{{ … }}` (so not blank), valid or not: the rule shared
    /// by the config-aware shape and by template validation (`item` is a root of `row` then, ADR 0033 §4).
    public static func hasEach(_ config: [String: JSONValue]) -> Bool {
        config["each"]?.stringValue.map(Template.containsExpression) ?? false
    }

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
        each = Self.readEach(&reader)
    }

    /// `each` must be exactly one `{{ expression }}`, so it renders to a typed value rather than text. Blank text
    /// reads as absent, like `null`, so a cleared inspector field writes one row. A syntax error is left to the
    /// template checks (`template_syntax`), which point at the position.
    private static func readEach(_ reader: inout ConfigReader) -> TemplateField? {
        guard let field = reader.template("each"), !field.raw.allSatisfy(\.isWhitespace) else { return nil }
        let isSingle = (try? Template.parse(field.raw).isSingleExpression) ?? true
        guard field.isTemplate, isSingle else {
            reader.report(
                "each",
                "expected a single {{ expression }} that gives an array, such as {{ get_humidity.readings }}."
            )
            return nil
        }
        return field
    }
}
