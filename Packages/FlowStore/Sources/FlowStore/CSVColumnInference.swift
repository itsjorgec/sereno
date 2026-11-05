// CSVColumnInference — "Add table from CSV" (D-74): identifiers and column types inferred from a decoded CSV, and
// the conversion of its cells into the JSON rows a user table stores (PRD §9.3). Pure; no database access.

import FlowEngine
import Foundation

/// One CSV column as the Add table sheet proposes it; `name` and `type` are the user's to change.
public struct InferredColumn: Sendable, Hashable, Identifiable {
    /// The column's position in each CSV row.
    public let index: Int
    /// The header cell as written in the file.
    public let header: String
    /// A valid, unique, non-reserved column identifier derived from `header`.
    public var name: String
    public var type: ColumnType
    /// Some sampled cell was empty, so some rows will read NULL.
    public let nullable: Bool
    /// Up to ``CSVColumnInference/exampleLimit`` distinct non-empty sampled cells.
    public let examples: [String]

    public var id: Int {
        index
    }

    public var declared: DeclaredColumn {
        DeclaredColumn(name: name, type: type)
    }

    public init(index: Int, header: String, name: String, type: ColumnType, nullable: Bool, examples: [String]) {
        self.index = index
        self.header = header
        self.name = name
        self.type = type
        self.nullable = nullable
        self.examples = examples
    }
}

/// A cell that does not convert to its column's type (after the user overrode an inferred type).
public struct CSVRowProblem: Sendable, Hashable, CustomStringConvertible {
    /// The 1-based data row; the header is not counted.
    public let row: Int
    public let column: String
    public let cell: String
    public let type: ColumnType

    public init(row: Int, column: String, cell: String, type: ColumnType) {
        self.row = row
        self.column = column
        self.cell = cell
        self.type = type
    }

    public var description: String {
        "Row \(row): “\(cell)” in \(column) is not a \(type.rawValue)."
    }
}

/// Every row converted, and the problems that block inserting them.
public struct CSVConversion: Sendable, Hashable {
    public let rows: [JSONValue]
    /// The first problems found, at most the limit passed to ``CSVColumnInference/convert(_:columns:problemLimit:)``.
    public let problems: [CSVRowProblem]
    /// Every problem, including the ones not listed.
    public let problemCount: Int
}

public enum CSVColumnInference {
    public static let defaultSampleLimit = 1000
    public static let exampleLimit = 3

    /// Cells a boolean column accepts, lower-cased.
    public static let booleanTokens: [String: Bool] = [
        "true": true, "false": false, "yes": true, "no": false, "1": true, "0": false,
    ]

    public struct ConversionError: Error, Equatable, Sendable {
        public let cell: String
        public let type: ColumnType
    }

    /// Columns for `header`, typed from the first `sampleLimit` rows.
    public static func infer(
        header: [String], rows: [[String]], sampleLimit: Int = defaultSampleLimit
    ) -> [InferredColumn] {
        let names = columnNames(for: header)
        let sample = rows.prefix(max(0, sampleLimit))
        return header.indices.map { index in
            let cells = sample.map { index < $0.count ? $0[index].trimmingCharacters(in: .whitespaces) : "" }
            let values = cells.filter { !$0.isEmpty }
            var examples: [String] = []
            for value in values where !examples.contains(value) {
                examples.append(value)
                if examples.count == exampleLimit {
                    break
                }
            }
            return InferredColumn(
                index: index, header: header[index], name: names[index], type: type(of: values),
                nullable: values.count < cells.count, examples: examples
            )
        }
    }

    /// Header cells as identifiers (`Temp (°C)` → `temp_c`): reserved names get `_value`, repeats `_2`, `_3`.
    public static func columnNames(for header: [String]) -> [String] {
        var used = UserTables.reservedColumnNames
        return header.map { cell in
            var base = TypeInference.columnName(from: cell.trimmingCharacters(in: .whitespaces))
            if UserTables.reservedColumnNames.contains(base) {
                base += "_value"
            }
            var name = base
            var suffix = 2
            while !used.insert(name).inserted {
                name = "\(base)_\(suffix)"
                suffix += 1
            }
            return name
        }
    }

    /// The type every non-empty value fits: boolean, then number, then datetime; anything else (or nothing) is text.
    public static func type(of values: [String]) -> ColumnType {
        let values = values.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !values.isEmpty else { return .text }
        if values.allSatisfy({ booleanTokens[$0.lowercased()] != nil }) {
            return .boolean
        }
        if values.allSatisfy({ number($0, strict: true) != nil }) {
            return .number
        }
        if values.allSatisfy({ TypeInference.timestamp(from: $0) != nil }) {
            return .datetime
        }
        return .text
    }

    /// A cell as the JSON value stored for `type`; an empty cell is `null`. `json` keeps a cell that is not JSON
    /// as a string, so only number, boolean and datetime can fail.
    public static func value(_ cell: String, as type: ColumnType) throws(ConversionError) -> JSONValue {
        let text = cell.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return .null }
        switch type {
        case .text:
            return .string(cell)
        case .number:
            guard let number = number(text, strict: false) else { throw ConversionError(cell: cell, type: type) }
            return .number(number)
        case .boolean:
            guard let flag = booleanTokens[text.lowercased()] else { throw ConversionError(cell: cell, type: type) }
            return .bool(flag)
        case .datetime:
            guard let stamp = TypeInference.timestamp(from: text) else {
                throw ConversionError(cell: cell, type: type)
            }
            return .string(stamp)
        case .json:
            return (try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))) ?? .string(cell)
        }
    }

    /// Each row as an object keyed by column name (empty cells left out), and every cell that failed.
    public static func convert(
        _ table: CSVTable, columns: [InferredColumn], problemLimit: Int = 20
    ) -> CSVConversion {
        var rows: [JSONValue] = []
        rows.reserveCapacity(table.rows.count)
        var problems: [CSVRowProblem] = []
        var problemCount = 0
        for (offset, cells) in table.rows.enumerated() {
            var members: [String: JSONValue] = [:]
            for column in columns where column.index < cells.count {
                let cell = cells[column.index]
                do {
                    let value = try value(cell, as: column.type)
                    if value != .null {
                        members[column.name] = value
                    }
                } catch {
                    problemCount += 1
                    if problems.count < problemLimit {
                        problems.append(CSVRowProblem(
                            row: offset + 1,
                            column: column.name,
                            cell: cell,
                            type: column.type
                        ))
                    }
                }
            }
            rows.append(.object(members))
        }
        return CSVConversion(rows: rows, problems: problems, problemCount: problemCount)
    }

    /// A decimal number. `strict` (inference) also refuses a leading zero like `02139`, so codes stay text.
    static func number(_ text: String, strict: Bool) -> Double? {
        guard text.contains(where: \.isNumber),
              text.allSatisfy({ $0.isASCII && ($0.isNumber || "+-.eE".contains($0)) }),
              let number = Double(text), number.isFinite else { return nil }
        if strict {
            let unsigned = text.drop { $0 == "+" || $0 == "-" }
            if unsigned.count > 1, unsigned.first == "0", unsigned.dropFirst().first?.isNumber == true {
                return nil
            }
        }
        return number
    }
}
