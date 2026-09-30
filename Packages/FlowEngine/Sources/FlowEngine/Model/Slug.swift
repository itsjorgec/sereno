// Slug — the validated identifier of an Action and of a Flow (DESIGN §8, PRD §6).
//
// No Foundation dependency: the grammar is checked scalar by scalar so the type stays usable
// from every layer and so `derive(from:)` behaves identically to the mockup's `slugify`
// (`mockups/01-canvas.html`).

/// A validated lower-snake identifier matching `^[a-z][a-z0-9_]*$` (DESIGN §8).
///
/// Slugs name actions inside templates (`{{ slug.field }}`, PRD §6.1), inside edges, and as a Flow's
/// own key (PRD §9.1). The grammar is enforced at construction, so every `Slug` value is valid.
public struct Slug: Sendable, Hashable, RawRepresentable, CustomStringConvertible, Comparable {
    /// The validated text of the slug.
    public let rawValue: String

    /// Creates a slug, or `nil` when `rawValue` does not match `^[a-z][a-z0-9_]*$` (DESIGN §8).
    public init?(rawValue: String) {
        guard Slug.isValid(rawValue) else { return nil }
        self.rawValue = rawValue
    }

    /// Wraps text that is already known to match the grammar. Callers inside the module are
    /// responsible for the guarantee; use `init?(rawValue:)` for anything user supplied.
    init(unchecked rawValue: String) {
        self.rawValue = rawValue
    }

    /// Slugs no template could reference: the keywords `true`, `false` and `null`, and `item`, the
    /// element root inside `map:`/`filter:` (ADR 0022 §5, §6 "Reserved slugs"). `init?(rawValue:)`
    /// still accepts them so older documents decode; ``derive(from:)`` never produces them and
    /// ``Flow/validate()`` reports them as `reservedSlug` errors.
    public static let reserved: Set<String> = ["true", "false", "null", "item"]

    /// The slug used when a name derives to nothing at all (DESIGN §8, mockup `slugify`).
    public static let fallback = Slug(unchecked: "action")

    /// Whether `candidate` matches the slug grammar `^[a-z][a-z0-9_]*$` (DESIGN §8).
    public static func isValid(_ candidate: String) -> Bool {
        var isFirst = true
        for scalar in candidate.unicodeScalars {
            switch scalar {
            case "a" ... "z":
                break
            case "0" ... "9", "_":
                if isFirst {
                    return false
                }
            default:
                return false
            }
            isFirst = false
        }
        return !isFirst // false for the empty string
    }

    /// Derives a slug from a display name: lowercase, every run of characters outside `[a-z0-9]`
    /// becomes a single `_`, leading and trailing `_` are trimmed, a leading non-letter is prefixed
    /// with `a_`, a ``reserved`` result gets `_action` appended (`True` → `true_action`, ADR 0022 §6),
    /// and an empty result falls back to `action` (DESIGN §8; mirrors the mockup's `slugify` in
    /// `mockups/01-canvas.html`, which the `a_` prefix extends so the result is always a legal slug).
    public static func derive(from name: String) -> Slug {
        var text = ""
        var separatorPending = false
        for scalar in name.lowercased().unicodeScalars {
            switch scalar {
            case "a" ... "z", "0" ... "9":
                if separatorPending, !text.isEmpty {
                    text.unicodeScalars.append("_")
                }
                separatorPending = false
                text.unicodeScalars.append(scalar)
            default:
                separatorPending = true
            }
        }
        guard let first = text.unicodeScalars.first else { return .fallback }
        if !("a" ... "z").contains(first) {
            text = "a_" + text
        }
        if reserved.contains(text) {
            text += "_action"
        }
        return Slug(rawValue: text) ?? .fallback
    }

    /// Returns the slug itself when it is free, otherwise the first of `slug_2`, `slug_3`, … that is
    /// not in `existing` (DESIGN §8; mirrors the mockup's `uniqueSlug`).
    public func uniqued(against existing: some Collection<Slug>) -> Slug {
        let taken = Set(existing)
        guard taken.contains(self) else { return self }
        var suffix = 2
        while suffix < Int.max {
            guard let candidate = Slug(rawValue: "\(rawValue)_\(suffix)") else { return self }
            if !taken.contains(candidate) {
                return candidate
            }
            suffix += 1
        }
        return self
    }

    public var description: String {
        rawValue
    }

    public static func < (lhs: Slug, rhs: Slug) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - Literals

extension Slug: ExpressibleByStringLiteral {
    /// String literals are programmer input, not user input, so an invalid literal is a programming
    /// error and traps rather than failing at run time (DESIGN §8).
    public init(stringLiteral value: String) {
        precondition(Slug.isValid(value), "Invalid slug literal \"\(value)\"; expected [a-z][a-z0-9_]*")
        self.init(unchecked: value)
    }
}

// MARK: - Codable

extension Slug: Codable {
    /// Decodes a slug, throwing `DecodingError.dataCorrupted` when the text breaks the grammar so a
    /// malformed `.flow.json` fails loudly on import (PRD §10).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let slug = Slug(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid slug \"\(raw)\"; expected [a-z][a-z0-9_]*"
            )
        }
        self = slug
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
