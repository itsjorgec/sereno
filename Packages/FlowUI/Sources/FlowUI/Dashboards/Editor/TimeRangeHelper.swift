// TimeRangeHelper — the panel editor's Time range row under the SQL field (D-119): a Column field with a menu of the
// last preview's columns (timestamp-looking ones first, free text allowed, `created_at` when nothing is known) and
// "Use dashboard time range", which reads the statement (D-119 note 2026-11-13): ` AND <column> BETWEEN :from AND
// :to` at the end of a top-level WHERE, else ` WHERE …` after the top-level FROM's clause, on its own line when the
// statement spans several; a statement it cannot place (no FROM, WITH, UNION / INTERSECT / EXCEPT) gets the clause
// at the SQL caret. The rules are the pure `TimeRangeInsert.place` over `SQLOutline`; the row is a view over
// `PanelEditorModel`.

import FlowStore
import SwiftUI

/// The pure rules of the Time range row (D-119).
public enum TimeRangeInsert {
    /// The column offered when no preview has run or none of its columns looks like a timestamp.
    public static let fallbackColumn = "created_at"
    /// The help line under the row.
    public static let help =
        "`:from` and `:to` follow the picker; `:bucket_seconds` groups line charts (see DESIGN §14)."

    /// The menu's columns: date-time columns and names ending in `_at` first, then the rest, each group in result
    /// order.
    public static func columnChoices(_ columns: [QueryResult.Column]) -> [String] {
        let (stamps, others) = columns.reduce(into: ([String](), [String]())) { groups, column in
            if looksLikeTimestamp(column) {
                groups.0.append(column.name)
            } else {
                groups.1.append(column.name)
            }
        }
        return stamps + others
    }

    /// The column the button uses when the field is blank: the first timestamp-looking column, else
    /// ``fallbackColumn``.
    public static func defaultColumn(_ columns: [QueryResult.Column]) -> String {
        columns.first(where: looksLikeTimestamp)?.name ?? fallbackColumn
    }

    static func looksLikeTimestamp(_ column: QueryResult.Column) -> Bool {
        column.type == .datetime || column.name.lowercased().hasSuffix("_at")
    }

    /// `<column> BETWEEN :from AND :to`; a name that is not a plain identifier is double-quoted.
    public static func clause(column: String) -> String {
        let name = column.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = name.first.map { $0.isLetter || $0 == "_" } == true
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        let quoted = plain ? name : "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        return "\(quoted) BETWEEN :from AND :to"
    }

    /// The button is off once the SQL names `:from`.
    public static func canInsert(into sql: String) -> Bool {
        !sql.contains(":from")
    }

    /// What one press does: `sql` with the clause placed by reading the statement (see ``TimeRangePlacement``), the
    /// caret after the clause, and where it went. `caret` (a UTF-16 offset) is used only by the fallback.
    public static func place(column: String, into sql: String, caret: Int?) -> TimeRangeEdit {
        let units = Array(sql.utf16)
        guard let anchor = SQLOutline(units)?.anchor() else {
            let (text, after) = insert(column: column, into: sql, at: caret)
            return TimeRangeEdit(sql: text, caret: after, placement: .atCaret)
        }
        let multiLine = anchor.statement.contains { units[$0] == newline || units[$0] == carriageReturn }
        let separator = !anchor.hasCondition ? " "
            : multiLine ? lineEnding(of: sql) + indent(ofLineAt: anchor.keyword, in: units) : " "
        let lead = !anchor.hasCondition ? "" : anchor.placement == .extendedWhere ? "AND " : "WHERE "
        let inserted = separator + lead + clause(column: column)
        var text = sql as NSString
        text = text.replacingCharacters(in: NSRange(location: anchor.insertAt, length: 0), with: inserted) as NSString
        var after = anchor.insertAt + inserted.utf16.count
        if let open = anchor.wrapFrom {
            // A top-level OR: `WHERE (a OR b) AND <clause>`, so the range applies to every row the WHERE keeps.
            text = text.replacingCharacters(in: NSRange(location: anchor.insertAt, length: 0), with: ")") as NSString
            text = text.replacingCharacters(in: NSRange(location: open, length: 0), with: "(") as NSString
            after += 2
        }
        return TimeRangeEdit(sql: text as String, caret: after, placement: anchor.placement)
    }

    private static let newline: UInt16 = 0x0A
    private static let carriageReturn: UInt16 = 0x0D

    /// `\r\n` when the text already uses it, else `\n`.
    static func lineEnding(of sql: String) -> String {
        let units = Array(sql.utf16)
        let crlf = units.indices.dropLast().contains { units[$0] == carriageReturn && units[$0 + 1] == newline }
        return crlf ? "\r\n" : "\n"
    }

    /// The spaces and tabs that start the line holding UTF-16 offset `offset`.
    static func indent(ofLineAt offset: Int, in units: [UInt16]) -> String {
        var start = offset
        while start > 0, units[start - 1] != newline, units[start - 1] != carriageReturn {
            start -= 1
        }
        var end = start
        while end < units.count, units[end] == 0x20 || units[end] == 0x09 {
            end += 1
        }
        return String(utf16CodeUnits: Array(units[start ..< end]), count: end - start)
    }

    /// `sql` with the clause inserted at `caret` (a UTF-16 offset, clamped; `nil` = the end), with a space added
    /// where it would touch a neighbouring character, and the caret after the inserted text.
    public static func insert(column: String, into sql: String, at caret: Int?) -> (sql: String, caret: Int) {
        let text = sql as NSString
        let offset = min(max(caret ?? text.length, 0), text.length)
        let before = offset > 0 ? text.substring(with: NSRange(location: offset - 1, length: 1)) : ""
        let after = offset < text.length ? text.substring(with: NSRange(location: offset, length: 1)) : ""
        let lead = before.isEmpty || before.first?.isWhitespace == true ? "" : " "
        let trail = after.isEmpty || after.first?.isWhitespace == true ? "" : " "
        let inserted = lead + clause(column: column) + trail
        let result = text.replacingCharacters(in: NSRange(location: offset, length: 0), with: inserted)
        return (result, offset + (lead + clause(column: column)).utf16.count)
    }
}

/// Where one press of "Use dashboard time range" put the clause (D-119 note 2026-11-13).
public enum TimeRangePlacement: Sendable, Equatable {
    /// ` AND <clause>` at the end of the statement's top-level WHERE.
    case extendedWhere
    /// ` WHERE <clause>` at the end of the top-level FROM's clause (the statement had no WHERE).
    case addedWhere
    /// At the SQL caret: the statement has no top-level FROM, starts with WITH, combines SELECTs with UNION /
    /// INTERSECT / EXCEPT, or could not be read (an unclosed quote, comment or parenthesis).
    case atCaret

    /// The line under the row after a press.
    public var note: String {
        switch self {
        case .extendedWhere: "Added to the end of the WHERE clause."
        case .addedWhere: "Added a WHERE clause after FROM."
        case .atCaret: "Inserted at the cursor: this statement has no single FROM to attach to."
        }
    }
}

/// The result of one press: the new SQL, the caret after the clause (UTF-16 offset) and where it went.
public struct TimeRangeEdit: Sendable, Equatable {
    public var sql: String
    public var caret: Int
    public var placement: TimeRangePlacement
}

/// The top level of one SQL statement as `TimeRangeInsert.place` needs it: its significant tokens (words,
/// punctuation, string literals and quoted identifiers as one token each; whitespace and `--` / `/* */` comments
/// skipped) with their parenthesis depth. `nil` when a quote, comment or parenthesis is left open.
struct SQLOutline {
    struct Token: Equatable {
        var start: Int
        var end: Int
        /// The upper-cased word for an identifier or keyword, `nil` for anything else.
        var word: String?
        var depth: Int
    }

    /// Where the clause goes in a statement that can be placed.
    struct Anchor {
        var placement: TimeRangePlacement
        /// The UTF-16 offset of the WHERE or FROM the clause attaches to.
        var keyword: Int
        /// The offset the clause is inserted at: the end of the anchored clause's last token.
        var insertAt: Int
        /// The WHERE has a condition (else the clause follows `WHERE` with no `AND`).
        var hasCondition: Bool
        /// Where to open a parenthesis when the WHERE's condition has a top-level OR.
        var wrapFrom: Int?
        /// The statement's offsets, first token to last, for the line-style check.
        var statement: Range<Int>
    }

    private(set) var tokens: [Token] = []
    /// The first top-level `;`, as an index into `tokens`.
    private(set) var semicolon: Int?

    init?(_ units: [UInt16]) {
        var scanner = Scanner(units: units)
        guard let tokens = scanner.scan() else { return nil }
        self.tokens = tokens
        semicolon = tokens.firstIndex { $0.depth == 0 && $0.word == nil && $0.end - $0.start == 1
            && units[$0.start] == 0x3B
        }
    }

    private static let clauseEnds: Set<String> = ["HAVING", "WINDOW", "LIMIT"]
    private static let byClauses: Set<String> = ["GROUP", "ORDER"]
    private static let compounds: Set<String> = ["UNION", "INTERSECT", "EXCEPT"]

    /// The WHERE (else FROM) to attach to, or `nil` for the caret fallback.
    func anchor() -> Anchor? {
        let cut = semicolon ?? tokens.count
        let statement = Array(tokens[..<cut])
        // Anything after a top-level `;` is a second statement.
        guard cut >= tokens.count - 1, let first = statement.first, let last = statement.last else { return nil }
        let top = statement.indices.filter { statement[$0].depth == 0 && statement[$0].word != nil }
        let words = top.map { statement[$0].word ?? "" }
        guard words.first != "WITH", !words.contains(where: Self.compounds.contains) else { return nil }
        let whereAt = top.first { statement[$0].word == "WHERE" }
        guard let keyword = whereAt ?? top.first(where: { statement[$0].word == "FROM" }) else { return nil }
        let end = clauseEnd(after: keyword, in: statement, top: top)
        let body = (keyword + 1) ..< end
        guard whereAt != nil || !body.isEmpty else { return nil }
        let hasOr = top.contains { body.contains($0) && statement[$0].word == "OR" }
        return Anchor(
            placement: whereAt == nil ? .addedWhere : .extendedWhere,
            keyword: statement[keyword].start,
            insertAt: statement[end - 1].end,
            hasCondition: !body.isEmpty || whereAt == nil,
            wrapFrom: hasOr ? statement[keyword + 1].start : nil,
            statement: first.start ..< last.end
        )
    }

    /// The index of the first top-level GROUP BY, HAVING, WINDOW, ORDER BY or LIMIT after `keyword`, else the
    /// statement's end.
    private func clauseEnd(after keyword: Int, in statement: [Token], top: [Int]) -> Int {
        let later = top.filter { $0 > keyword }
        for (position, index) in later.enumerated() {
            let word = statement[index].word ?? ""
            let next = position + 1 < later.count ? statement[later[position + 1]].word : nil
            if Self.clauseEnds.contains(word) || (Self.byClauses.contains(word) && next == "BY") {
                return index
            }
        }
        return statement.count
    }

    /// One pass over the UTF-16 units.
    private struct Scanner {
        let units: [UInt16]
        var index = 0
        var depth = 0

        mutating func scan() -> [Token]? {
            var tokens: [Token] = []
            while index < units.count {
                let unit = units[index]
                let start = index
                if Self.isSpace(unit) {
                    index += 1
                    continue
                }
                if let skipped = skipComment(unit) {
                    guard skipped else { return nil }
                    continue
                }
                if let close = Self.closingQuote[unit] {
                    guard skipQuoted(close: close) else { return nil }
                    tokens.append(Token(start: start, end: index, word: nil, depth: depth))
                    continue
                }
                if Self.isWordUnit(unit) || isParameterStart(unit) {
                    tokens.append(readWord(from: start))
                    continue
                }
                guard punctuation(unit) else { return nil }
                tokens.append(Token(start: start, end: index, word: nil, depth: unit == 0x28 ? depth - 1 : depth))
            }
            return depth == 0 ? tokens : nil
        }

        /// `nil` when `unit` starts no comment, `false` for an unclosed block comment.
        private mutating func skipComment(_ unit: UInt16) -> Bool? {
            let next = index + 1 < units.count ? units[index + 1] : 0
            if unit == 0x2D, next == 0x2D {
                while index < units.count, units[index] != 0x0A, units[index] != 0x0D {
                    index += 1
                }
                return true
            }
            guard unit == 0x2F, next == 0x2A else { return nil }
            index += 2
            while index + 1 < units.count {
                if units[index] == 0x2A, units[index + 1] == 0x2F {
                    index += 2
                    return true
                }
                index += 1
            }
            index = units.count
            return false
        }

        /// Skips `'…'`, `"…"`, `` `…` `` or `[…]` (a doubled closing quote stays inside); `false` when unclosed.
        private mutating func skipQuoted(close: UInt16) -> Bool {
            index += 1
            while index < units.count {
                if units[index] == close {
                    if close != 0x5D, index + 1 < units.count, units[index + 1] == close {
                        index += 2
                        continue
                    }
                    index += 1
                    return true
                }
                index += 1
            }
            return false
        }

        /// `:name` / `@name` (a parameter, which is never a keyword) or a word.
        private func isParameterStart(_ unit: UInt16) -> Bool {
            (unit == 0x3A || unit == 0x40) && index + 1 < units.count && Self.isWordUnit(units[index + 1])
        }

        /// A word, or a parameter (`word == nil`) when it starts with `:` or `@`.
        private mutating func readWord(from start: Int) -> Token {
            index += 1
            while index < units.count, Self.isWordUnit(units[index]) {
                index += 1
            }
            let parameter = units[start] == 0x3A || units[start] == 0x40
            let word = String(utf16CodeUnits: Array(units[start ..< index]), count: index - start).uppercased()
            return Token(start: start, end: index, word: parameter ? nil : word, depth: depth)
        }

        /// Advances over one punctuation unit, tracking depth; `false` on a `)` with no `(`.
        private mutating func punctuation(_ unit: UInt16) -> Bool {
            index += 1
            if unit == 0x28 {
                depth += 1
            } else if unit == 0x29 {
                depth -= 1
            }
            return depth >= 0
        }

        static let closingQuote: [UInt16: UInt16] = [0x27: 0x27, 0x22: 0x22, 0x60: 0x60, 0x5B: 0x5D]

        static func isSpace(_ unit: UInt16) -> Bool {
            unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0x0C || unit == 0x0B
        }

        /// Letters, digits, `_`, `$`, and every non-ASCII unit (SQLite accepts those in identifiers).
        static func isWordUnit(_ unit: UInt16) -> Bool {
            (0x30 ... 0x39).contains(unit) || (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit)
                || unit == 0x5F || unit == 0x24 || unit >= 0x80
        }
    }
}

/// The Time range row and its help line (D-119), under the SQL field.
struct TimeRangeHelperRow: View {
    let model: PanelEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            LabeledRow("Time range") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    RoundedTextField(
                        model.defaultTimeRangeColumn,
                        text: Binding(get: { model.timeRangeColumn }, set: { model.timeRangeColumn = $0 }),
                        monospaced: true
                    )
                    .accessibilityLabel("Column")
                    columnMenu
                    SecondaryButton("Use dashboard time range", density: .dense) { model.insertTimeRange() }
                        .disabled(!model.canInsertTimeRange)
                        .help("Adds \(TimeRangeInsert.clause(column: model.effectiveTimeRangeColumn)) to the query")
                }
            }
            if let placement = model.timeRangePlacement {
                Text(placement.note)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(LocalizedStringKey(TimeRangeInsert.help))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var columnMenu: some View {
        Menu {
            let choices = model.timeRangeColumnChoices
            if choices.isEmpty {
                Text("Run the query to list its columns")
            }
            ForEach(choices, id: \.self) { name in
                Button(name) { model.timeRangeColumn = name }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp6, height: DesignTokens.Spacing.sp6)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Columns of the last preview")
        .accessibilityLabel("Choose a column")
    }
}
