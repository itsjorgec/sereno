// CommandLint — best-effort warnings about a command file's body, and the programs it execs (ADR 0042 §4, D-164,
// D-165).

import Foundation

/// A lint warning shown in the Settings row detail; never blocks approval or a run (ADR 0042 §4, open question 12).
public enum CommandLintWarning: Sendable, Hashable {
    case usesEval
    /// `sh -c`, `bash -c` or `zsh -c`; the shell's name.
    case usesShellDashC(String)
    /// `$@` or `$*` outside `"$@"` / `"$*"`.
    case unquotedArguments
    /// `exec` followed by a program that is not an absolute path.
    case relativeExec

    /// The D-164 warning line.
    public var message: String {
        switch self {
        case .usesEval: "Uses eval: arguments could run as code."
        case let .usesShellDashC(shell): "Uses \(shell) -c: arguments could run as code."
        case .unquotedArguments: "$@ is not quoted: write \"$@\"."
        case .relativeExec: "Runs a program without a full path."
        }
    }
}

/// Reads a command file's body as text, without understanding shell (ADR 0042 §4 "Best-effort lint").
public enum CommandLint {
    /// The warnings for a file's bytes, in a fixed order, each once. Comment lines (`#`…) are skipped; a file that is
    /// not UTF-8 has none.
    private static func invokesDashC(_ line: String, shell: String) -> Bool {
        matches(line, "(^|[^A-Za-z0-9_/])(/[^ ]*/)?\(shell)[ \t]+-c([^A-Za-z0-9_]|$)")
    }

    public static func warnings(_ data: Data) -> [CommandLintWarning] {
        let lines = bodyLines(data)
        var found: [CommandLintWarning] = []
        func add(_ warning: CommandLintWarning) {
            if !found.contains(warning) {
                found.append(warning)
            }
        }
        if lines.contains(where: { matches($0, "(^|[^A-Za-z0-9_])eval([^A-Za-z0-9_]|$)") }) {
            add(.usesEval)
        }
        for shell in ["sh", "bash", "zsh"] where lines.contains(where: { invokesDashC($0, shell: shell) }) {
            add(.usesShellDashC(shell))
        }
        if lines.contains(where: hasUnquotedArguments) {
            add(.unquotedArguments)
        }
        if lines.flatMap(execTargets).contains(where: { !isAbsoluteOrDynamic($0) }) {
            add(.relativeExec)
        }
        return found
    }

    /// The absolute paths found right after `exec`, unquoted, unique, in order, at most `limit` (D-165 names up to
    /// two in the approval sheet).
    public static func execPaths(_ data: Data, limit: Int = 2) -> [String] {
        var paths: [String] = []
        for target in bodyLines(data).flatMap(execTargets) {
            let path = unquoted(target)
            if path.hasPrefix("/"), !paths.contains(path) {
                paths.append(path)
            }
            if paths.count == limit {
                break
            }
        }
        return paths
    }

    // MARK: - Helpers

    private static func bodyLines(_ data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return CommandHeader.lines(of: text).dropFirst().compactMap { line in
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            return trimmed.hasPrefix("#") || trimmed.isEmpty ? nil : String(trimmed)
        }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex ..< text.endIndex, in: text)) != nil
    }

    private static func hasUnquotedArguments(_ line: String) -> Bool {
        let scalars = Array(line.unicodeScalars)
        var index = 0
        while index < scalars.count {
            defer { index += 1 }
            guard scalars[index] == "$" else { continue }
            let rest = scalars[(index + 1)...]
            let form = if rest.starts(with: ["@"]) || rest.starts(with: ["*"]) {
                1
            } else if rest.starts(with: ["{", "@", "}"]) || rest.starts(with: ["{", "*", "}"]) {
                3
            } else {
                0
            }
            guard form > 0 else { continue }
            let before = index > 0 ? scalars[index - 1] : nil
            let afterIndex = index + 1 + form
            let after = afterIndex < scalars.count ? scalars[afterIndex] : nil
            if before != "\"" || after != "\"" {
                return true
            }
        }
        return false
    }

    /// The word after each `exec` in a line (`exec /opt/homebrew/bin/speedtest …` gives the path). Options such as
    /// `exec -a name prog` are skipped to the program.
    private static func execTargets(_ line: String) -> [String] {
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var targets: [String] = []
        var index = 0
        while index < words.count {
            let word = words[index].trimmingCharacters(in: CharacterSet(charactersIn: ";&|("))
            index += 1
            guard word == "exec" else { continue }
            while index < words.count, words[index].hasPrefix("-") {
                index += words[index] == "-a" ? 2 : 1
            }
            if index < words.count {
                targets.append(words[index].trimmingCharacters(in: CharacterSet(charactersIn: ";&|()")))
            }
        }
        return targets
    }

    private static func unquoted(_ word: String) -> String {
        word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    /// Absolute, or built at run time (`"$@"`, `$PROG`), which the lint cannot judge.
    private static func isAbsoluteOrDynamic(_ word: String) -> Bool {
        let bare = unquoted(word)
        return bare.hasPrefix("/") || bare.hasPrefix("$")
    }
}
