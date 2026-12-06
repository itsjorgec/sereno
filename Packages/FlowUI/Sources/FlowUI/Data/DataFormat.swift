// DataFormat — text the Data tab shows: cells, counts, sizes, relative times, the footer range, ⌘C CSV, row JSON,
// and "Written by" from the Flows' Store actions (DESIGN §10). Pure and tested on macOS.

import FlowEngine
import FlowStore
import Foundation

enum DataFormat {
    /// The short type tag (mockup 04 `TYPE_TAG`): the SQL autocomplete's column badge, the Columns popover and the
    /// Filter editor's Column menu. The grid header no longer draws it (D-170).
    static func typeTag(_ type: ColumnType) -> String {
        switch type {
        case .text: "str"
        case .number: "num"
        case .boolean: "bool"
        case .datetime: "ts"
        case .json: "json"
        }
    }

    /// The header menu's type line (D-170): the type in words, since the header shows the name only.
    static func typeCaption(_ type: ColumnType) -> String {
        switch type {
        case .text: "Text column"
        case .number: "Number column"
        case .boolean: "Boolean column"
        case .datetime: "Date and time column"
        case .json: "JSON column"
        }
    }

    /// A cell on one line: scalars bare, JSON compact with sorted keys, `null` as `NULL`.
    static func cellText(_ value: JSONValue) -> String {
        switch value {
        case .null: "NULL"
        case let .string(text): text.replacingOccurrences(of: "\n", with: " ")
        case .bool, .number, .array, .object: value.description
        }
    }

    /// `1,204`.
    static func count(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    /// `2.1 MB`; `—` when SQLite's `dbstat` is unavailable.
    static func bytes(_ value: Int64?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    /// `just now`, `3 min ago`, `5 h ago`, `2 d ago`, else the date; `—` when there is none.
    static func relative(_ date: Date?, now: Date) -> String {
        guard let date else { return "—" }
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86400: return "\(Int(seconds / 3600)) h ago"
        case ..<(7 * 86400): return "\(Int(seconds / 86400)) d ago"
        default: return date.formatted(.iso8601.year().month().day())
        }
    }

    /// The footer's range: `1–25 of 1,204`, or `0 rows`.
    static func range(offset: Int, shown: Int, matching: Int) -> String {
        guard shown > 0 else { return matching == 0 ? "0 rows" : "No rows on this page" }
        return "\(count(offset + 1))–\(count(offset + shown)) of \(count(matching))"
    }

    /// CSV for ⌘C: a header row of column names, then one line per selected row (DESIGN §10).
    static func csv(columns: [GridColumn], rows: [[JSONValue]]) -> String {
        CSVFormat.encode([columns.map(\.name)] + rows.map { $0.map(CSVFormat.cell) })
    }

    /// A row as one JSON object for the row-detail sheet and Copy JSON.
    static func rowObject(columns: [GridColumn], values: [JSONValue]) -> JSONValue {
        var members: [String: JSONValue] = [:]
        for (column, value) in zip(columns, values) {
            members[column.name] = value
        }
        return .object(members)
    }

    /// The top-level keys of a `data` value that could become columns: scalar or missing types, not already one.
    static func promotableKeys(in values: [JSONValue], existing: Set<String>) -> [String] {
        var keys: Set<String> = []
        for value in values {
            for (key, member) in value.objectValue ?? [:] where !existing.contains(key) {
                if case .object = member {
                    continue
                }
                if case .array = member {
                    continue
                }
                if SQLIdentifier.isValid(key), !UserTables.reservedColumnNames.contains(key) {
                    keys.insert(key)
                }
            }
        }
        return keys.sorted()
    }

    /// The type a key's sampled values suggest when promoting it.
    static func suggestedType(for key: String, in values: [JSONValue]) -> ColumnType {
        let type = TypeInference.infer(values.compactMap { $0[key] })
        return type == .json ? .text : type
    }

    /// A file name turned into a table name: `Sensor Log (2).csv` → `sensor_log_2`.
    static func tableName(fromFilename filename: String) -> String {
        let base = (filename as NSString).deletingPathExtension
        let name = TypeInference.columnName(from: base)
        return name == "column" ? "imported" : name
    }

    /// `readings-2026-09-30.csv`; `-filtered` when only matching rows are exported.
    static func exportFilename(table: String, format: DataExportFormat, filtered: Bool, now: Date) -> String {
        let day = now.formatted(.iso8601.year().month().day())
        return "\(table)-\(day)\(filtered ? "-filtered" : "").\(format.fileExtension)"
    }
}

/// CSV or JSON export (DESIGN §10 "Export (CSV/JSON, filtered or all)").
public enum DataExportFormat: String, CaseIterable, Sendable, Hashable {
    case csv
    case json

    var fileExtension: String {
        rawValue
    }

    var label: String {
        rawValue.uppercased()
    }
}

/// "Written by" (DESIGN §10): the Flow and action slugs whose Store action writes each table.
enum DataWriters {
    /// Table name → `flow_slug/action_slug`, sorted, for every Store action naming a table.
    static func tables(in flows: [Flow]) -> [String: [String]] {
        var writers: [String: [String]] = [:]
        for flow in flows {
            for action in flow.actions where action.type == .store {
                guard let table = action.config["table"]?.stringValue, !table.isEmpty else { continue }
                writers[table, default: []].append("\(flow.slug)/\(action.slug)")
            }
        }
        return writers.mapValues { $0.sorted() }
    }
}
