// SQLAutocomplete — schema-aware completion for the Data tab's query mode (DESIGN §10 "Query mode"; mockup 04
// `sqlContextAt`/`sqlItemsFor`). After FROM/JOIN → tables; after SELECT/WHERE/ORDER BY/a comma → the columns of the
// tables in FROM with type badges; after a column in WHERE → operators; otherwise keywords and SQLite functions.
// Pure: offsets are UTF-16, like UITextView's.

import FlowStore
import Foundation
import Observation

/// A table the autocomplete knows: its user-facing name and columns (from `PRAGMA table_xinfo`).
public struct SQLSchemaTable: Sendable, Hashable {
    public let name: String
    public let rowCount: Int
    public let columns: [GridColumn]

    public init(name: String, rowCount: Int, columns: [GridColumn]) {
        self.name = name
        self.rowCount = rowCount
        self.columns = columns
    }

    /// A built-in view (`builtin_device_events`, `builtin_flow_runs`, `builtin_flows`) is named as itself; a user table
    /// is `user_<name>`.
    public var isBuiltIn: Bool {
        UserTables.builtinViews.contains(name)
    }

    /// What SQL names the table.
    public var physicalName: String {
        isBuiltIn ? name : UserTables.tableNamePrefix + name
    }
}

/// What the caret position asks for.
public struct SQLCompletionContext: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case table
        /// Columns of `tables` (all tables when empty); `star` adds `*` right after SELECT.
        case column(tables: [String], qualified: Bool, star: Bool)
        case comparison
        case keyword
        /// Inside a string literal or a comment: nothing to offer.
        case none
    }

    public let kind: Kind
    /// The identifier typed so far, which the accepted item replaces.
    public let term: String
    /// UTF-16 offset where `term` starts.
    public let start: Int
}

/// One candidate.
public struct SQLCompletion: Sendable, Hashable, Identifiable {
    public let label: String
    public let insert: String
    public let badge: String
    public let detail: String?
    /// Where the caret lands relative to the end of `insert` (`-1` between a function's parentheses).
    public let caretOffset: Int

    public var id: String {
        "\(badge):\(label)"
    }

    public init(label: String, insert: String? = nil, badge: String, detail: String? = nil, caretOffset: Int = 0) {
        self.label = label
        self.insert = insert ?? label
        self.badge = badge
        self.detail = detail
        self.caretOffset = caretOffset
    }
}

/// A replacement in the editor's text, in UTF-16 offsets.
public struct SQLEdit: Sendable, Hashable {
    public let range: Range<Int>
    public let replacement: String
    public let caret: Int

    /// `text` with the edit applied.
    public func applied(to text: String) -> String {
        let units = Array(text.utf16)
        let head = String(decoding: units[..<range.lowerBound], as: UTF16.self)
        let tail = String(decoding: units[range.upperBound...], as: UTF16.self)
        return head + replacement + tail
    }
}

public enum SQLAutocomplete {
    public static let keywords = [
        "SELECT", "FROM", "WHERE", "AND", "OR", "NOT", "ORDER BY", "GROUP BY", "HAVING", "ASC", "DESC", "LIMIT",
        "OFFSET", "DISTINCT", "AS", "IN", "BETWEEN", "LIKE", "IS", "NULL", "JOIN", "ON", "WITH", "CASE", "WHEN",
        "THEN", "ELSE", "END",
    ]
    public static let functions = [
        "COUNT", "SUM", "AVG", "MIN", "MAX", "ROUND", "ABS", "COALESCE", "IFNULL", "LOWER", "UPPER", "LENGTH",
        "SUBSTR", "date", "datetime", "strftime", "julianday", "json_extract", "json_each", "json_array_length",
    ]
    public static let comparisons = [
        "=",
        "!=",
        "<>",
        ">",
        ">=",
        "<",
        "<=",
        "LIKE",
        "IN",
        "IS NULL",
        "IS NOT NULL",
        "BETWEEN",
    ]

    /// Words after which a column belongs. `BY` covers ORDER BY and GROUP BY.
    static let columnAfter: Set<String> = ["SELECT", "WHERE", "AND", "OR", "NOT", "ON", "BY", "HAVING", "DISTINCT"]
    static let clauses: [String: String] = [
        "SELECT": "select", "FROM": "from", "JOIN": "from", "ON": "on", "WHERE": "where", "HAVING": "where",
        "LIMIT": "limit", "OFFSET": "limit",
    ]

    // MARK: Lexing

    struct Token: Hashable {
        enum Kind: Hashable { case word, number, string, op, punct }
        let text: String
        let kind: Kind
    }

    /// Words, numbers, strings (`''` escapes), quoted identifiers, comparison operators and punctuation;
    /// `--` comments are skipped. `open` is true when the text ends inside a string or comment.
    static func tokens(_ units: ArraySlice<UInt16>) -> (tokens: [Token], open: Bool) {
        var tokens: [Token] = []
        var index = units.startIndex
        func text(_ range: Range<Int>) -> String {
            String(decoding: units[range], as: UTF16.self)
        }
        while index < units.endIndex {
            let unit = units[index]
            let next = index + 1 < units.endIndex ? units[index + 1] : 0
            if isSpace(unit) {
                index += 1
            } else if unit == 0x2D, next == 0x2D { // --
                guard let end = units[index...].firstIndex(of: 0x0A) else { return (tokens, true) }
                index = end + 1
            } else if unit == 0x27 || unit == 0x22 { // ' or "
                guard let end = quoteEnd(units, from: index) else { return (tokens, true) }
                let quoted = text(index ..< end)
                tokens.append(unit == 0x22
                    ? Token(text: String(quoted.dropFirst().dropLast()), kind: .word)
                    : Token(text: quoted, kind: .string))
                index = end
            } else if isWordStart(unit) {
                let end = units[index...].firstIndex { !isWordPart($0) } ?? units.endIndex
                tokens.append(Token(text: text(index ..< end), kind: .word))
                index = end
            } else if isDigit(unit) {
                let end = units[index...].firstIndex { !isDigit($0) && $0 != 0x2E } ?? units.endIndex
                tokens.append(Token(text: text(index ..< end), kind: .number))
                index = end
            } else {
                let token = symbol(units, at: index)
                tokens.append(token)
                index += token.text.utf16.count
            }
        }
        return (tokens, false)
    }

    /// The offset just past the quote that closes the one at `start` (a doubled quote escapes); `nil` if open.
    static func quoteEnd(_ units: ArraySlice<UInt16>, from start: Int) -> Int? {
        let quote = units[start]
        var end = start + 1
        while end < units.endIndex {
            if units[end] == quote {
                guard end + 1 < units.endIndex, units[end + 1] == quote else { return end + 1 }
                end += 2
            } else {
                end += 1
            }
        }
        return nil
    }

    /// A two-character comparison operator, a one-character operator, or punctuation.
    static func symbol(_ units: ArraySlice<UInt16>, at index: Int) -> Token {
        let pair = String(decoding: units[index ..< min(index + 2, units.endIndex)], as: UTF16.self)
        if ["!=", "<>", ">=", "<="].contains(pair) {
            return Token(text: pair, kind: .op)
        }
        let single = String(decoding: units[index ..< index + 1], as: UTF16.self)
        return Token(text: single, kind: "=<>".contains(single) ? .op : .punct)
    }

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x0A || unit == 0x0D || unit == 0x09
    }

    static func isDigit(_ unit: UInt16) -> Bool {
        (0x30 ... 0x39).contains(unit)
    }

    static func isWordStart(_ unit: UInt16) -> Bool {
        (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit) || unit == 0x5F
    }

    static func isWordPart(_ unit: UInt16) -> Bool {
        isWordStart(unit) || isDigit(unit)
    }

    // MARK: Context

    /// The schema table an identifier names (`user_readings` or `readings`, any case).
    static func table(named identifier: String, in schema: [SQLSchemaTable]) -> SQLSchemaTable? {
        let lowered = identifier.lowercased()
        let bare = lowered.hasPrefix(UserTables.tableNamePrefix)
            ? String(lowered.dropFirst(UserTables.tableNamePrefix.count)) : lowered
        return schema.first { $0.name == bare }
    }

    /// Tables named after FROM or JOIN anywhere in `text` (commas continue the list).
    public static func sourceTables(in text: String, schema: [SQLSchemaTable]) -> [SQLSchemaTable] {
        let tokens = tokens(ArraySlice(Array(text.utf16))).tokens
        var found: [SQLSchemaTable] = []
        for (index, token) in tokens.enumerated() where ["FROM", "JOIN"].contains(token.text.uppercased()) {
            var cursor = index + 1
            var expectName = true
            while cursor < tokens.count {
                if expectName, tokens[cursor].kind == .word {
                    if let table = table(named: tokens[cursor].text, in: schema), !found.contains(table) {
                        found.append(table)
                    }
                    expectName = false
                } else if !expectName, tokens[cursor].text == "," {
                    expectName = true
                } else if !expectName, tokens[cursor].kind == .word,
                          !keywords.contains(tokens[cursor].text.uppercased())
                {
                    // an alias: `FROM user_readings r`
                } else {
                    break
                }
                cursor += 1
            }
        }
        return found
    }

    /// What to offer at `caret` (UTF-16 offset) in `text`.
    public static func context(text: String, caret: Int, schema: [SQLSchemaTable]) -> SQLCompletionContext {
        let units = Array(text.utf16)
        let caret = min(max(0, caret), units.count)
        var start = caret
        while start > 0, isWordPart(units[start - 1]) {
            start -= 1
        }
        if start < caret, !isWordStart(units[start]) {
            start = caret // a number, not an identifier
        }
        let term = String(decoding: units[start ..< caret], as: UTF16.self)
        let (tokens, open) = tokens(units[0 ..< start])
        guard !open else { return SQLCompletionContext(kind: .none, term: term, start: start) }
        let kind = kind(after: tokens, sources: sourceTables(in: text, schema: schema).map(\.name), schema: schema)
        return SQLCompletionContext(kind: kind, term: term, start: start)
    }

    private static func kind(after tokens: [Token], sources: [String], schema: [SQLSchemaTable]) -> SQLCompletionContext
        .Kind
    {
        guard let last = tokens.last else { return .keyword }
        let lastWord = last.text.uppercased()
        if last.text == ".", tokens.count >= 2, tokens[tokens.count - 2].kind == .word,
           let table = table(named: tokens[tokens.count - 2].text, in: schema)
        {
            return .column(tables: [table.name], qualified: true, star: false)
        }
        let clause = currentClause(tokens)
        if (last.kind == .word && (lastWord == "FROM" || lastWord == "JOIN")) ||
            (last.text == "," && clause == "from")
        {
            return .table
        }
        if last.kind == .word, columnAfter.contains(lastWord) {
            return .column(tables: sources, qualified: false, star: lastWord == "SELECT")
        }
        if last.text == ",", ["select", "order", "group"].contains(clause) {
            return .column(tables: sources, qualified: false, star: false)
        }
        if last.text == "(", clause == "select" || clause == "where" {
            return .column(tables: sources, qualified: false, star: false)
        }
        if last.kind == .word, clause == "where" || clause == "on",
           schema.filter({ sources.isEmpty || sources.contains($0.name) })
           .contains(where: { $0.columns.contains { $0.name == last.text } })
        {
            return .comparison
        }
        return .keyword
    }

    /// The clause the last clause keyword opened: select, from, where, on, order, group or limit.
    static func currentClause(_ tokens: [Token]) -> String {
        var clause = ""
        for (index, token) in tokens.enumerated() where token.kind == .word {
            let word = token.text.uppercased()
            if word == "BY" {
                clause = index > 0 && tokens[index - 1].text.uppercased() == "GROUP" ? "group" : "order"
            } else if let named = clauses[word] {
                clause = named
            }
        }
        return clause
    }

    // MARK: Items

    /// The candidates for `context`, ranked by fuzzy match on the typed term; `openTable` breaks ties.
    public static func completions(
        for context: SQLCompletionContext, schema: [SQLSchemaTable], openTable: String? = nil
    ) -> [SQLCompletion] {
        let pool: [SQLCompletion]
        switch context.kind {
        case .none:
            return []
        case .table:
            let ordered = schema.filter { $0.name == openTable } + schema.filter { $0.name != openTable }
            pool = ordered.map {
                SQLCompletion(label: $0.physicalName, badge: "table", detail: "\(DataFormat.count($0.rowCount)) rows")
            }
        case let .column(tables, qualified, star):
            let chosen = tables.isEmpty ? schema : schema.filter { tables.contains($0.name) }
            let prefix = !qualified && chosen.count > 1
            var items = star ? [SQLCompletion(label: "*", badge: "all", detail: "every column")] : []
            for table in chosen {
                for column in table.columns {
                    let label = prefix ? "\(table.physicalName).\(column.name)" : column.name
                    items.append(SQLCompletion(label: label, badge: column.typeTag))
                }
            }
            pool = items
        case .comparison:
            pool = comparisons.map { SQLCompletion(label: $0, badge: "op") }
        case .keyword:
            pool = keywords.map { SQLCompletion(label: $0, badge: "kw") }
                + functions.map { SQLCompletion(label: "\($0)()", insert: "\($0)()", badge: "fn", caretOffset: -1) }
        }
        return FuzzyMatch.rank(pool, by: context.term) { $0.label }
    }

    /// The popover's group header (mockup 04 `SQL_AC_GROUP`).
    public static func header(for context: SQLCompletionContext) -> String {
        switch context.kind {
        case .table: "Tables"
        case let .column(tables, _, _) where tables.count == 1:
            "Columns · \(UserTables.builtinViews.contains(tables[0]) ? tables[0] : "user_" + tables[0])"
        case .column: "Columns"
        case .comparison: "Operators"
        case .keyword, .none: "Keywords & functions"
        }
    }
}

/// The query editor's autocomplete state machine (DESIGN §8 keys: ↑↓ move · ↩/⇥ accept · ⎋ close; ⌃Space opens).
@MainActor
@Observable
public final class SQLAutocompleteModel {
    public var schema: [SQLSchemaTable]
    /// The table open in the grid, offered first after FROM.
    public var openTable: String?
    public private(set) var isOpen = false
    public private(set) var context: SQLCompletionContext?
    public private(set) var completions: [SQLCompletion] = []
    public private(set) var selectedIndex = 0
    @ObservationIgnored private var caret = 0

    public init(schema: [SQLSchemaTable] = [], openTable: String? = nil) {
        self.schema = schema
        self.openTable = openTable
    }

    public var header: String {
        context.map(SQLAutocomplete.header(for:)) ?? ""
    }

    /// Rows for `ReferenceAutocompleteRow`, the `{{` popover's row view.
    public var items: [AutocompleteItem] {
        completions.map {
            AutocompleteItem(label: $0.label, detail: $0.detail, typeBadge: $0.badge, step: $0.insert, kind: .key)
        }
    }

    /// After an edit: opens on a typed identifier, a `.` after a table, or a fresh position after a word that
    /// expects a table, a column or an operator; closes otherwise. `explicit` (⌃Space) opens wherever it can.
    public func update(text: String, caret: Int, explicit: Bool = false) {
        self.caret = caret
        let context = SQLAutocomplete.context(text: text, caret: caret, schema: schema)
        let units = Array(text.utf16)
        let afterSpace = caret > 0 && caret <= units.count
            && (SQLAutocomplete.isSpace(units[caret - 1]) || units[caret - 1] == 0x2C || units[caret - 1] == 0x2E)
        let automatic: Bool = switch context.kind {
        case .none: false
        case .keyword: !context.term.isEmpty
        case .table, .column, .comparison: !context.term.isEmpty || afterSpace
        }
        guard explicit || automatic else {
            close()
            return
        }
        let completions = SQLAutocomplete.completions(for: context, schema: schema, openTable: openTable)
        guard !completions.isEmpty, !(completions.count == 1 && completions[0].insert == context.term) else {
            close()
            return
        }
        self.context = context
        self.completions = completions
        selectedIndex = 0
        isOpen = true
    }

    public func close() {
        isOpen = false
        completions = []
        context = nil
        selectedIndex = 0
    }

    public func moveSelection(by delta: Int) {
        guard !completions.isEmpty else { return }
        selectedIndex = (selectedIndex + delta + completions.count) % completions.count
    }

    public func select(index: Int) {
        guard completions.indices.contains(index) else { return }
        selectedIndex = index
    }

    /// The edit that inserts the selected (or `index`th) candidate in place of the typed term, and closes.
    public func accept(at index: Int? = nil) -> SQLEdit? {
        let index = index ?? selectedIndex
        guard isOpen, let context, completions.indices.contains(index) else { return nil }
        let item = completions[index]
        let end = context.start + item.insert.utf16.count
        close()
        return SQLEdit(range: context.start ..< caret, replacement: item.insert, caret: end + item.caretOffset)
    }
}
