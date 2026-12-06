// CommandLineDiff — the unified line diff "Review changes…" shows between the approved copy and the file now
// (D-165, ADR 0042 §8). Pure: common prefix and suffix are kept, the middle is diffed by longest common subsequence,
// and a middle too large to diff in memory falls back to "all old lines removed, all new lines added".

import Foundation

struct CommandDiffLine: Sendable, Hashable {
    enum Kind: Sendable, Hashable {
        case same
        case added
        case removed
        /// A run of unchanged lines left out of the unified view; `text` is "… N unchanged lines".
        case gap
    }

    var kind: Kind
    var text: String

    /// The unified-diff prefix: "+", "-", a space, or nothing for a gap.
    var marker: String {
        switch kind {
        case .same: " "
        case .added: "+"
        case .removed: "-"
        case .gap: ""
        }
    }
}

enum CommandLineDiff {
    /// The largest middle (old lines × new lines) diffed by LCS; above it the fallback applies.
    static let maxCells = 4_000_000

    /// Splits `data` into lines (a final newline adds no empty line). Bytes that are not UTF-8 have no lines: an
    /// approvable file is UTF-8 by the header check (ADR 0042 §4).
    static func lines(_ data: Data) -> [String] {
        guard let text = String(bytes: data, encoding: .utf8) else { return [] }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    /// Every line of both versions in order, each `same`, `removed` or `added` (removals before additions).
    static func diff(old: [String], new: [String]) -> [CommandDiffLine] {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix]
        {
            suffix += 1
        }
        let oldMiddle = Array(old[prefix ..< old.count - suffix])
        let newMiddle = Array(new[prefix ..< new.count - suffix])
        var result = old[..<prefix].map { CommandDiffLine(kind: .same, text: $0) }
        result += middle(old: oldMiddle, new: newMiddle)
        result += old[(old.count - suffix)...].map { CommandDiffLine(kind: .same, text: $0) }
        return result
    }

    /// The unified view: changed lines with `context` unchanged lines around each change; longer unchanged runs
    /// become one `gap` line. Identical inputs give an empty array.
    static func unified(old: [String], new: [String], context: Int = 3) -> [CommandDiffLine] {
        let all = diff(old: old, new: new)
        let changed = all.indices.filter { all[$0].kind != .same }
        guard !changed.isEmpty else { return [] }
        var keep = Array(repeating: false, count: all.count)
        for index in changed {
            for near in max(0, index - context) ... min(all.count - 1, index + context) {
                keep[near] = true
            }
        }
        var result: [CommandDiffLine] = []
        var skipped = 0
        for (index, line) in all.enumerated() {
            if keep[index] {
                if skipped > 0 {
                    result.append(gap(skipped))
                    skipped = 0
                }
                result.append(line)
            } else {
                skipped += 1
            }
        }
        if skipped > 0 {
            result.append(gap(skipped))
        }
        return result
    }

    private static func gap(_ count: Int) -> CommandDiffLine {
        CommandDiffLine(kind: .gap, text: count == 1 ? "… 1 unchanged line" : "… \(count) unchanged lines")
    }

    private static func middle(old: [String], new: [String]) -> [CommandDiffLine] {
        let removed = old.map { CommandDiffLine(kind: .removed, text: $0) }
        let added = new.map { CommandDiffLine(kind: .added, text: $0) }
        guard !old.isEmpty, !new.isEmpty, old.count * new.count <= maxCells else { return removed + added }
        // lengths[i][j] = LCS length of old[i...] and new[j...], in one flat array.
        let width = new.count + 1
        var lengths = [Int32](repeating: 0, count: (old.count + 1) * width)
        for i in stride(from: old.count - 1, through: 0, by: -1) {
            for j in stride(from: new.count - 1, through: 0, by: -1) {
                lengths[i * width + j] = old[i] == new[j]
                    ? lengths[(i + 1) * width + j + 1] + 1
                    : max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        var result: [CommandDiffLine] = []
        var i = 0
        var j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                result.append(CommandDiffLine(kind: .same, text: old[i]))
                i += 1
                j += 1
            } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] {
                result.append(CommandDiffLine(kind: .removed, text: old[i]))
                i += 1
            } else {
                result.append(CommandDiffLine(kind: .added, text: new[j]))
                j += 1
            }
        }
        result += old[i...].map { CommandDiffLine(kind: .removed, text: $0) }
        result += new[j...].map { CommandDiffLine(kind: .added, text: $0) }
        return result
    }
}
