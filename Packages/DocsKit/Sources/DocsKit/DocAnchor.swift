import Foundation

/// A heading a link can target.
public struct DocAnchor: Sendable, Hashable {
    public var anchor: String
    public var title: String
    public var level: Int

    public init(anchor: String, title: String, level: Int) {
        self.anchor = anchor
        self.title = title
        self.level = level
    }

    /// GitHub's heading-id rule (ADR 0043 §4): lower-case; letters, digits, spaces, `-` and `_` kept, everything
    /// else dropped; each space becomes `-`. So `Part 1 — Google Cloud, once` is `part-1--google-cloud-once`.
    public static func slug(_ text: String) -> String {
        var out = ""
        for character in text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            if character.isLetter || character.isNumber || character == "-" || character == "_" {
                out.append(character)
            } else if character == " " {
                out.append("-")
            }
        }
        return out
    }
}

/// Hands out unique anchors in document order: a repeated id gets `-1`, `-2`, as on GitHub.
struct DocAnchorSlugger {
    private var used: Set<String> = []

    mutating func anchor(for text: String) -> String {
        let base = DocAnchor.slug(text)
        var candidate = base
        var counter = 0
        while used.contains(candidate) {
            counter += 1
            candidate = "\(base)-\(counter)"
        }
        used.insert(candidate)
        return candidate
    }
}
