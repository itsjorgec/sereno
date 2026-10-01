// UserTables+Transfer — CSV/JSON export and import with inferred column types for the Data tab (DESIGN §10
// "Import… (CSV/JSON with preview and inferred types)", "Export (CSV/JSON, filtered or all)", D-33).
import FlowEngine
import Foundation
import GRDB

// MARK: - CSV

/// RFC 4180 CSV: comma-separated, `"`-quoted when a field holds a comma, quote, line break or edge whitespace.
public enum CSVFormat {
    /// Why a CSV text could not be read.
    public enum ParseError: Error, Equatable, Sendable, CustomStringConvertible {
        case unterminatedQuote(line: Int)

        public var description: String {
            switch self {
            case let .unterminatedQuote(line): "A quoted field that starts on line \(line) never ends."
            }
        }
    }

    /// One field, quoted only when it has to be.
    public static func field(_ text: String) -> String {
        let needsQuotes = text.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }
            || text.first?.isWhitespace == true || text.last?.isWhitespace == true
        guard needsQuotes else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Rows joined with `\n`, no trailing newline.
    public static func encode(_ rows: [[String]]) -> String {
        rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\n")
    }

    /// A JSON value as a CSV cell: scalars bare (`21.5`, `true`, text), `null` empty, objects/arrays as JSON.
    public static func cell(_ value: JSONValue) -> String {
        switch value {
        case .null: ""
        case let .string(text): text
        case .bool, .number, .array, .object: value.description
        }
    }

    /// Parses CSV into rows of fields; accepts `\n` and `\r\n`, a leading BOM, and quoted line breaks.
    /// Blank lines are skipped.
    public static func parse(_ text: String) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var quoteLine = 1
        var line = 1
        var characters = Array(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        characters.append("\n")
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if inQuotes {
                if character == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    if character == "\n" || character == "\r\n" {
                        line += 1
                    }
                    field.append(character)
                }
            } else if character == "\"", field.isEmpty {
                inQuotes = true
                quoteLine = line
            } else if character == "," {
                row.append(field)
                field = ""
            } else if character == "\n" || character == "\r\n" || character == "\r" {
                row.append(field)
                field = ""
                if !(row.count == 1 && row[0].isEmpty) {
                    rows.append(row)
                }
                row = []
                line += 1
            } else {
                field.append(character)
            }
            index += 1
        }
        guard !inQuotes else { throw ParseError.unterminatedQuote(line: quoteLine) }
        return rows
    }
}

// MARK: - Type inference

/// Infers a column type from imported values and converts values to it (DESIGN §10 "inferred types").
public enum TypeInference {
    /// Whether `text` is an ISO-8601 timestamp or a `yyyy-MM-dd` date.
    public static func isTimestamp(_ text: String) -> Bool {
        timestamp(from: text) != nil
    }

    /// `text` as the store's timestamp text (`2026-09-30T18:04:05.250Z`), or `nil` when it is not a date.
    /// A bare `yyyy-MM-dd` means midnight UTC.
    public static func timestamp(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 10, trimmed.first?.isNumber == true else { return nil }
        if let date = StoreTimestamp.date(from: trimmed) {
            return StoreTimestamp.string(from: date)
        }
        let day = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()
        if trimmed.count == 10, let date = try? day.parse(trimmed) {
            return StoreTimestamp.string(from: date)
        }
        return nil
    }

    /// The type one value suggests; `nil` for null and empty text, which say nothing.
    public static func type(of value: JSONValue) -> ColumnType? {
        switch value {
        case .null: return nil
        case .bool: return .boolean
        case .number: return .number
        case .array, .object: return .json
        case let .string(raw):
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                return nil
            }
            if ["true", "false"].contains(text.lowercased()) {
                return .boolean
            }
            if let number = Double(text), number.isFinite, text.lowercased() != "nan" {
                return .number
            }
            if isTimestamp(text) {
                return .datetime
            }
            if let first = text.first, first == "{" || first == "[",
               (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) != nil
            {
                return .json
            }
            return .text
        }
    }

    /// The column type for `values`: the one type every informative value agrees on, else `text`
    /// (`json` when every value is JSON-shaped); `text` when nothing is informative.
    public static func infer(_ values: some Sequence<JSONValue>) -> ColumnType {
        let types = Set(values.compactMap(type(of:)))
        guard types.count == 1, let only = types.first else { return .text }
        return only
    }

    /// `value` converted to `type`; `nil` means "leave the key out" (empty cells read NULL). A value that does not
    /// convert is kept as text rather than dropped.
    public static func convert(_ value: JSONValue, to type: ColumnType) -> JSONValue? {
        guard case let .string(raw) = value else { return value.isNull ? nil : value }
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            return nil
        }
        switch type {
        case .text: return .string(raw)
        case .number: return Double(text).map(JSONValue.number) ?? .string(raw)
        case .boolean:
            switch text.lowercased() {
            case "true", "1": return .bool(true)
            case "false", "0": return .bool(false)
            default: return .string(raw)
            }
        case .datetime: return .string(timestamp(from: text) ?? raw)
        case .json: return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(raw)
        }
    }

    /// A header turned into a column name `[a-z][a-z0-9_]*`: lower-cased, other characters become `_`.
    public static func columnName(from header: String) -> String {
        var name = ""
        for scalar in header.lowercased().unicodeScalars {
            let allowed = ("a" ... "z").contains(scalar) || ("0" ... "9").contains(scalar)
            if allowed {
                name.unicodeScalars.append(scalar)
            } else if !name.hasSuffix("_") {
                name.append("_")
            }
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if name.first?.isNumber == true {
            name = "c_" + name
        }
        return name.isEmpty ? "column" : name
    }
}

// MARK: - Import preview

/// What an import will write, shown before anything is written (DESIGN §10 "Import… with preview").
public struct ImportPreview: Sendable, Hashable {
    /// One incoming column: the data key it becomes, the source header, and the inferred (editable) type.
    public struct Column: Sendable, Hashable, Identifiable {
        public var name: String
        public var sourceName: String
        public var type: ColumnType

        public var id: String {
            name
        }

        public init(name: String, sourceName: String, type: ColumnType) {
            self.name = name
            self.sourceName = sourceName
            self.type = type
        }
    }

    public var columns: [Column]
    /// The source values per row, keyed by column name (CSV cells are strings until typed).
    public var sourceRows: [[String: JSONValue]]
    /// A source `created_at` per row, normalized, when the source had one.
    public var createdAt: [String?]
    /// Source columns that are not imported (`id`, `data`, `updated_at`).
    public var skippedColumns: [String]

    public init(
        columns: [Column], sourceRows: [[String: JSONValue]], createdAt: [String?], skippedColumns: [String]
    ) {
        self.columns = columns
        self.sourceRows = sourceRows
        self.createdAt = createdAt
        self.skippedColumns = skippedColumns
    }

    /// The rows as they will be stored: each column's values converted to its type.
    public var typedRows: [JSONValue] {
        sourceRows.map { source in
            var members: [String: JSONValue] = [:]
            for column in columns {
                if let value = source[column.name].flatMap({ TypeInference.convert($0, to: column.type) }) {
                    members[column.name] = value
                }
            }
            return .object(members)
        }
    }

    /// The columns a new table declares: every non-JSON column whose name is valid and not reserved.
    public var declaredColumns: [DeclaredColumn] {
        columns.filter {
            $0.type != .json && SQLIdentifier.isValid($0.name) && !UserTables.reservedColumnNames.contains($0.name)
        }
        .map { DeclaredColumn(name: $0.name, type: $0.type) }
    }

    /// Reads CSV: the first row is the header.
    public static func csv(_ text: String) throws -> ImportPreview {
        let rows = try CSVFormat.parse(text)
        guard let header = rows.first else { return ImportPreview(
            columns: [],
            sourceRows: [],
            createdAt: [],
            skippedColumns: []
        ) }
        let records = rows.dropFirst().map { fields in
            Dictionary(zip(header, fields).map { ($0, JSONValue.string($1)) }, uniquingKeysWith: { first, _ in first })
        }
        return build(keys: header, records: Array(records))
    }

    /// Reads a JSON array of objects (or one object). Sereno's own export shape `{ id, created_at, updated_at,
    /// data: { … } }` imports its `data` and keeps `created_at`.
    public static func json(_ text: String) throws -> ImportPreview {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let elements = value.arrayValue ?? [value]
        var keys: [String] = []
        var seen: Set<String> = []
        let records = elements.compactMap { element -> [String: JSONValue]? in
            guard var members = element.objectValue else { return nil }
            if let data = members["data"]?.objectValue, members["id"] != nil {
                let created = members["created_at"]
                members = data
                members["created_at"] = created
            }
            for key in members.keys.sorted() where seen.insert(key).inserted {
                keys.append(key)
            }
            return members
        }
        return build(keys: keys, records: records)
    }

    private static func build(keys: [String], records: [[String: JSONValue]]) -> ImportPreview {
        var columns: [Column] = []
        var used: Set<String> = []
        var skipped: [String] = []
        var createdKey: String?
        for key in keys {
            var name = TypeInference.columnName(from: key)
            if name == "created_at" {
                createdKey = key
                continue
            }
            if ["id", "data", "updated_at"].contains(name) {
                skipped.append(key)
                continue
            }
            if UserTables.reservedColumnNames.contains(name) {
                name += "_value"
            }
            var unique = name
            var suffix = 2
            while !used.insert(unique).inserted {
                unique = "\(name)_\(suffix)"
                suffix += 1
            }
            let type = TypeInference.infer(records.lazy.map { $0[key] ?? .null })
            columns.append(Column(name: unique, sourceName: key, type: type))
        }
        let rows = records.map { record in
            Dictionary(uniqueKeysWithValues: columns.compactMap { column in record[column.sourceName].map { (
                column.name,
                $0
            ) } })
        }
        let created = records.map { record in
            createdKey.flatMap { record[$0]?.stringValue }.flatMap(TypeInference.timestamp(from:))
        }
        return ImportPreview(columns: columns, sourceRows: rows, createdAt: created, skippedColumns: skipped)
    }
}

/// What an import did.
public struct ImportResult: Sendable, Hashable {
    /// The table did not exist and was created with the preview's declared columns.
    public let createdTable: Bool
    public let insertedRows: Int

    public init(createdTable: Bool, insertedRows: Int) {
        self.createdTable = createdTable
        self.insertedRows = insertedRows
    }
}

// MARK: - Export

/// One exported row.
struct ExportRecord {
    let id: Int64
    let createdAt: String
    let updatedAt: String
    let data: JSONValue
}

extension UserTables {
    /// `(id, created_at, updated_at, data)` for every row `query` matches, in its order.
    static func exportRecords(
        table: String, query: RowQuery?, now: Date, db: Database
    ) throws -> [ExportRecord] {
        let physical = try physicalName(of: table)
        let columns = try schema(of: table, db: db)
        let query = query ?? RowQuery()
        let request = try SQL(sql: "SELECT id, created_at, updated_at, data FROM \(physical.quoted)")
            + whereSQL(query, columns: columns, now: now) + orderSQL(query.sort, columns: columns)
        let (sql, arguments) = try request.build(db)
        return try Row.fetchAll(db, sql: sql, arguments: arguments).map { row in
            ExportRecord(
                id: (row["id"] as Int64?) ?? 0,
                createdAt: (row["created_at"] as String?) ?? "",
                updatedAt: (row["updated_at"] as String?) ?? "",
                data: jsonValue(row["data"], as: .json)
            )
        }
    }

    static func exportCSV(table: String, query: RowQuery?, now: Date, db: Database) throws -> String {
        let records = try exportRecords(table: table, query: query, now: now, db: db)
        let declared = try schema(of: table, db: db).filter(\.isGenerated).map(\.name)
        var keys = declared
        var seen = Set(declared)
        for key in records.flatMap({ ($0.data.objectValue ?? [:]).keys }).sorted() where seen.insert(key).inserted {
            keys.append(key)
        }
        // A data key named like a built-in column is exported as `data.<key>` so the header stays unique.
        let header = ["id", "created_at", "updated_at"] + keys
            .map { reservedColumnNames.contains($0) ? "data.\($0)" : $0 }
        let lines = records.map { record in
            let members = record.data.objectValue ?? [:]
            return [String(record.id), record.createdAt, record.updatedAt]
                + keys.map { CSVFormat.cell(members[$0] ?? .null) }
        }
        return CSVFormat.encode([header] + lines)
    }

    static func exportJSON(table: String, query: RowQuery?, now: Date, db: Database) throws -> String {
        let records = try exportRecords(table: table, query: query, now: now, db: db)
        let array = JSONValue.array(records.map { record in
            .object([
                "id": .number(Double(record.id)),
                "created_at": .string(record.createdAt),
                "updated_at": .string(record.updatedAt),
                "data": record.data,
            ])
        })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try String(bytes: encoder.encode(array), encoding: .utf8) ?? "[]"
    }
}

// MARK: - Import

public extension UserTables {
    /// Writes a preview's rows into `table`, creating it (with the preview's typed columns) when it is missing.
    /// One transaction: either every row lands or none does.
    @discardableResult
    func importRows(into table: String, preview: ImportPreview) async throws -> ImportResult {
        try await database.write { db in try UserTables.importRows(into: table, preview: preview, db: db) }
    }

    /// Infers types from CSV text and imports it.
    @discardableResult
    func importRows(into table: String, csv: String) async throws -> ImportResult {
        try await importRows(into: table, preview: ImportPreview.csv(csv))
    }

    /// Infers types from a JSON array of objects and imports it.
    @discardableResult
    func importRows(into table: String, json: String) async throws -> ImportResult {
        try await importRows(into: table, preview: ImportPreview.json(json))
    }

    /// ``importRows(into:preview:)`` inside a caller-owned transaction.
    static func importRows(into table: String, preview: ImportPreview, db: Database) throws -> ImportResult {
        let physical = try physicalName(of: table)
        let exists = try db.tableExists(physical.rawValue)
        if !exists {
            try createTable(table, columns: preview.declaredColumns, db: db)
        }
        let statement = try db.makeStatement(sql: """
        INSERT INTO \(physical.quoted) (data, created_at, updated_at)
        VALUES (?, coalesce(?, \(timestampDefault)), coalesce(?, \(timestampDefault)))
        """)
        for (row, created) in zip(preview.typedRows, preview.createdAt) {
            try statement.execute(arguments: [row.description, created, created])
        }
        return ImportResult(createdTable: !exists, insertedRows: preview.sourceRows.count)
    }
}
