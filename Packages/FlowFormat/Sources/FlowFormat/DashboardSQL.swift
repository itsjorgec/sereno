// DashboardSQL — the tables a panel's SQL names, read from the text alone (D-127, ADR 0031 §3).
//
// The import sheet and the validator need to say which tables a dashboard reads, and refuse a document whose SQL
// names a table the query guard would refuse (`runs`, `flows`, `sqlite_master`, …), before anything is saved and
// without a database. This is a lexical reading: strings, comments and quoted identifiers are tokenised as SQLite
// does, then every table source after `FROM` or `JOIN` (and the comma-separated sources of a `FROM` list) is
// collected, minus the names a `WITH` clause defines. It is not the guard: FlowStore still compiles every panel
// statement and checks the region it reads at query time (`UserTables.checkTables`), so a statement that hides a
// table from this reading is still refused when it runs.
import Foundation

/// The tables panel SQL reads, and whether the query guard admits each (D-127).
public enum DashboardSQL {
    /// How the query guard treats a name a statement reads.
    public enum Access: Sendable, Hashable {
        /// `user_<name>`: a user table; it may or may not exist in this database.
        case userTable
        /// One of ``builtinViews``.
        case builtinView
        /// A table behind `builtin_device_events` that FlowStore also admits by name (`device_state_log`,
        /// `devices_cache`, D-57).
        case viewSource
        /// `json_each` / `json_tree`, the table-valued functions the guard allows.
        case tableFunction
        /// Anything else: engine tables (`runs`, `flows`, `action_executions`, …), `sqlite_*`, `pragma_*`, other
        /// schemas, unknown functions. A panel naming one cannot be imported.
        case refused
    }

    /// The read-only views every dashboard may read (FlowStore `UserTables.builtinViews`).
    public static let builtinViews = ["builtin_device_events", "builtin_flow_runs", "builtin_flows"]
    /// The tables behind `builtin_device_events` that the guard admits by name (FlowStore
    /// `UserTables.builtinViewTables`).
    public static let viewSources = ["device_state_log", "devices_cache"]
    /// The table-valued functions the guard leaves allowed.
    public static let tableFunctions = ["json_each", "json_tree"]

    /// The allowlist in one sentence, for messages.
    public static let allowlistText = "panels read only user tables (user_*) and the built-in views "
        + "builtin_device_events, builtin_flow_runs and builtin_flows"

    /// How the guard treats `name` (lower-cased, as returned by ``tablesRead(_:)``).
    public static func access(_ name: String) -> Access {
        let name = name.lowercased()
        if builtinViews.contains(name) {
            return .builtinView
        }
        if viewSources.contains(name) {
            return .viewSource
        }
        if tableFunctions.contains(name) {
            return .tableFunction
        }
        if name.hasPrefix("user_"), name.count > 5, !name.contains(".") {
            return .userTable
        }
        return .refused
    }

    /// Every table, view or table-valued function `sql` reads, lower-cased, in first-seen order, without the names
    /// its `WITH` clauses define. A schema-qualified name keeps its schema unless it is `main` or `temp`.
    public static func tablesRead(_ sql: String) -> [String] {
        let tokens = SQLTokenizer.tokens(sql)
        let ctes = cteNames(tokens)
        var seen: Set<String> = []
        var result: [String] = []
        func add(_ name: String) {
            guard !ctes.contains(name), seen.insert(name).inserted else { return }
            result.append(name)
        }
        for (index, token) in tokens.enumerated() {
            guard case let .word(word) = token else { continue }
            switch word {
            case "from":
                guard !isDistinctFrom(tokens, at: index) else { continue }
                sources(tokens, from: index + 1, list: true).forEach(add)
            case "join":
                sources(tokens, from: index + 1, list: false).forEach(add)
            default:
                continue
            }
        }
        return result
    }

    /// The names in ``tablesRead(_:)`` the guard refuses.
    public static func refusedTables(_ sql: String) -> [String] {
        tablesRead(sql).filter { access($0) == .refused }
    }

    /// The named parameters a panel may use (FlowStore `PanelQueryParameters.names`; ADR 0031 §3, ADR 0041 §7):
    /// `:home` is the dashboard's home id, or `NULL` on an All-homes dashboard.
    public static let panelParameters: Set<String> = [":from", ":to", ":bucket_seconds", ":home"]

    /// Every bound parameter `sql` names, as written (case kept), in first-seen order; parameters inside strings
    /// and comments are not read.
    public static func parameters(_ sql: String) -> [String] {
        var seen: Set<String> = []
        return SQLTokenizer.tokens(sql).compactMap { token in
            guard case let .parameter(name) = token, seen.insert(name).inserted else { return nil }
            return name
        }
    }

    /// The parameters in ``parameters(_:)`` outside ``panelParameters`` (`?` included): FlowStore fails a panel
    /// naming one.
    public static func unknownParameters(_ sql: String) -> [String] {
        parameters(sql).filter { !panelParameters.contains($0) }
    }

    // MARK: - Reading

    /// The sources of one `FROM` (comma-separated when `list`) or `JOIN`, starting at `start`. A parenthesised
    /// source (a subquery or a nested join) is skipped whole: its own `FROM`s are read by the outer scan.
    private static func sources(_ tokens: [SQLToken], from start: Int, list: Bool) -> [String] {
        var names: [String] = []
        var index = start
        while index < tokens.count {
            switch tokens[index] {
            case .open:
                index = SQLTokenizer.afterGroup(tokens, at: index)
            case .word, .quoted:
                guard let (name, next) = qualifiedName(tokens, at: index) else { return names }
                names.append(name)
                index = next
                if index < tokens.count, tokens[index] == .open {
                    index = SQLTokenizer.afterGroup(tokens, at: index)
                }
            default:
                return names
            }
            index = afterAlias(tokens, at: index)
            guard list, index < tokens.count, tokens[index] == .comma else { return names }
            index += 1
        }
        return names
    }

    /// `name`, `schema.name` or a quoted form of either, at `index`; `nil` when the word there is a keyword.
    private static func qualifiedName(_ tokens: [SQLToken], at index: Int) -> (String, Int)? {
        guard let first = tokens[index].identifier(allowKeywords: false) else { return nil }
        if index + 2 < tokens.count, tokens[index + 1] == .dot,
           let second = tokens[index + 2].identifier(allowKeywords: true)
        {
            let name = ["main", "temp"].contains(first) ? second : "\(first).\(second)"
            return (name, index + 3)
        }
        return (first, index + 1)
    }

    /// Past an optional `AS alias` or bare alias after a source.
    private static func afterAlias(_ tokens: [SQLToken], at index: Int) -> Int {
        var index = index
        if index < tokens.count, tokens[index] == .word("as") {
            index += 1
            return index < tokens.count && tokens[index].identifier(allowKeywords: true) != nil ? index + 1 : index
        }
        if index < tokens.count, tokens[index].identifier(allowKeywords: false) != nil {
            return index + 1
        }
        return index
    }

    /// `IS [NOT] DISTINCT FROM` compares two values; its `FROM` names no table.
    private static func isDistinctFrom(_ tokens: [SQLToken], at index: Int) -> Bool {
        index > 0 && tokens[index - 1] == .word("distinct")
            && index > 1 && [SQLToken.word("is"), .word("not")].contains(tokens[index - 2])
    }

    /// The names `WITH` clauses define: `name AS (`, `name AS [NOT] MATERIALIZED (`, `name(columns) AS (`.
    private static func cteNames(_ tokens: [SQLToken]) -> Set<String> {
        var names: Set<String> = []
        for index in tokens.indices {
            guard let name = tokens[index].identifier(allowKeywords: false) else { continue }
            var next = index + 1
            if next < tokens.count, tokens[next] == .open {
                next = SQLTokenizer.afterGroup(tokens, at: next)
            }
            guard next < tokens.count, tokens[next] == .word("as") else { continue }
            next += 1
            if next < tokens.count, tokens[next] == .word("not") {
                next += 1
            }
            if next < tokens.count, tokens[next] == .word("materialized") {
                next += 1
            }
            if next < tokens.count, tokens[next] == .open {
                names.insert(name)
            }
        }
        return names
    }
}

// MARK: - Tokens

/// One lexical token of SQLite SQL, as far as table names need: words lower-cased, quoted identifiers kept apart
/// (so `"from"` is a name, not the keyword), punctuation that shapes a source list, and everything else.
enum SQLToken: Hashable {
    case word(String)
    case quoted(String)
    case open
    case close
    case comma
    case dot
    /// A bound parameter as written (`:from`, `?`, `?1`, `@x`, `$x`).
    case parameter(String)
    case other

    /// Keywords that end a source or cannot be an alias.
    static let keywords: Set<String> = [
        "all", "and", "as", "by", "cross", "distinct", "except", "exists", "from", "full", "group", "having",
        "in", "indexed", "inner", "intersect", "is", "join", "left", "limit", "natural", "not", "null", "offset",
        "on", "or", "order", "outer", "returning", "right", "select", "set", "union", "using", "values", "where",
        "window", "with",
    ]

    /// The name this token spells, lower-cased: a quoted identifier always, a word unless it is a keyword (or
    /// `allowKeywords`).
    func identifier(allowKeywords: Bool) -> String? {
        switch self {
        case let .quoted(name): name.lowercased()
        case let .word(word): allowKeywords || !Self.keywords.contains(word) ? word : nil
        default: nil
        }
    }
}

enum SQLTokenizer {
    static func tokens(_ sql: String) -> [SQLToken] {
        let scalars = Array(sql.unicodeScalars)
        var tokens: [SQLToken] = []
        var index = 0
        while index < scalars.count {
            let (token, next) = token(scalars, at: index)
            if let token {
                tokens.append(token)
            }
            index = max(next, index + 1)
        }
        return tokens
    }

    private static let punctuation: [Unicode.Scalar: SQLToken] = ["(": .open, ")": .close, ",": .comma, ".": .dot]
    /// Opening quote → closing quote. `'…'` is a string literal; the others quote an identifier.
    private static let quotes: [Unicode.Scalar: Unicode.Scalar] = ["'": "'", "\"": "\"", "`": "`", "[": "]"]
    /// A bound parameter (`:from`, `?1`, `@x`, `$x`): its name is not a word of the statement.
    private static let parameterPrefixes: Set<Unicode.Scalar> = [":", "@", "$", "?"]

    /// The token that starts at `index` (`nil` for whitespace and comments) and the index after it.
    private static func token(_ scalars: [Unicode.Scalar], at index: Int) -> (SQLToken?, Int) {
        let scalar = scalars[index]
        let next = index + 1 < scalars.count ? scalars[index + 1] : nil
        if CharacterSet.whitespacesAndNewlines.contains(scalar) {
            return (nil, index + 1)
        }
        if scalar == "-", next == "-" {
            return (nil, run(scalars, from: index) { $0 != "\n" })
        }
        if scalar == "/", next == "*" {
            return (nil, blockCommentEnd(scalars, from: index + 2))
        }
        if let token = punctuation[scalar] {
            return (token, index + 1)
        }
        if let closing = quotes[scalar] {
            let (text, end) = quoted(scalars, from: index, closing: closing)
            return (scalar == "'" ? .other : .quoted(text), end)
        }
        if isWordStart(scalar) {
            let end = run(scalars, from: index, while: isWordPart)
            let word = String(String.UnicodeScalarView(scalars[index ..< end]))
            return (.word(word.lowercased()), end)
        }
        if parameterPrefixes.contains(scalar) {
            let end = run(scalars, from: index + 1, while: isWordPart)
            return (.parameter(String(String.UnicodeScalarView(scalars[index ..< end]))), end)
        }
        if isDigit(scalar) {
            return (.other, run(scalars, from: index) { isWordPart($0) || $0 == "." })
        }
        return (.other, index + 1)
    }

    /// The first index from `start` whose scalar fails `matches`, or the end.
    private static func run(
        _ scalars: [Unicode.Scalar], from start: Int, while matches: (Unicode.Scalar) -> Bool
    ) -> Int {
        var index = start
        while index < scalars.count, matches(scalars[index]) {
            index += 1
        }
        return index
    }

    /// The index after the `*/` that closes a block comment whose text starts at `start`, or the end.
    private static func blockCommentEnd(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        var index = start
        while index + 1 < scalars.count, !(scalars[index] == "*" && scalars[index + 1] == "/") {
            index += 1
        }
        return min(index + 2, scalars.count)
    }

    /// The text between `scalars[start]` and its closing quote (a doubled closing quote is one literal quote), and
    /// the index after the closing quote (the end for an unterminated one).
    private static func quoted(
        _ scalars: [Unicode.Scalar], from start: Int, closing: Unicode.Scalar
    ) -> (String, Int) {
        var text = String.UnicodeScalarView()
        var index = start + 1
        while index < scalars.count {
            if scalars[index] == closing {
                if closing != "]", index + 1 < scalars.count, scalars[index + 1] == closing {
                    text.append(closing)
                    index += 2
                    continue
                }
                return (String(text), index + 1)
            }
            text.append(scalars[index])
            index += 1
        }
        return (String(text), index)
    }

    /// The index after the group that opens at `index` (balanced parentheses), or the end.
    static func afterGroup(_ tokens: [SQLToken], at index: Int) -> Int {
        var depth = 0
        var index = index
        while index < tokens.count {
            switch tokens[index] {
            case .open: depth += 1
            case .close:
                depth -= 1
                if depth == 0 {
                    return index + 1
                }
            default: break
            }
            index += 1
        }
        return index
    }

    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        ("0" ... "9").contains(scalar)
    }

    private static func isWordStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || scalar == "_" || scalar.value > 127
    }

    private static func isWordPart(_ scalar: Unicode.Scalar) -> Bool {
        isWordStart(scalar) || isDigit(scalar) || scalar == "$"
    }
}
