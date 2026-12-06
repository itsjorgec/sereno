import Foundation

/// One search hit: the page, the heading it hit (nil: the top of the page) and a one-line snippet.
public struct DocSearchResult: Sendable, Hashable {
    public enum Field: Int, Sendable, Hashable, Comparable {
        case body = 1, description, heading, title

        public static func < (lhs: Field, rhs: Field) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public var pageID: String
    public var title: String
    public var section: String
    /// The heading to open the page at; nil when the hit is the page itself (its title or description).
    public var anchor: String?
    public var heading: String?
    public var snippet: String
    /// The weakest field any query term had to be found in; results sort by it first.
    public var field: Field
    public var score: Int
}

/// An in-memory full-text index over the visible pages (ADR 0043 §5, D-173). Build it once, off the main actor.
///
/// Words are folded for case, width and diacritics. Every query term must match somewhere in the page; the last term
/// matches as a prefix (search as you type), the others whole. Title matches rank above heading matches, above
/// description, above body. Nothing about a search is stored or sent.
public struct DocsIndex: Sendable {
    private struct Part: Sendable {
        var anchor: String?
        var heading: String?
        var headingWords: Set<String>
        var bodyWords: Set<String>
        var bodyText: String
    }

    private struct Entry: Sendable {
        var page: DocPage
        var titleWords: Set<String>
        var descriptionWords: Set<String>
        var parts: [Part]
    }

    private let entries: [Entry]

    public init(library: DocsLibrary) {
        self.init(pages: library.pages)
    }

    /// Indexes `pages`, leaving hidden ones out.
    public init(pages: [DocPage]) {
        entries = pages.filter { !$0.hidden }.map(Self.entry)
    }

    /// Results, best first, at most `limit`. An empty query has none.
    public func search(_ query: String, limit: Int = 20) -> [DocSearchResult] {
        let terms = DocText.tokens(query)
        guard !terms.isEmpty, limit > 0 else { return [] }
        var results: [DocSearchResult] = []
        for entry in entries {
            if let result = match(entry, terms: terms) {
                results.append(result)
            }
        }
        results.sort {
            if $0.score != $1.score {
                return $0.score > $1.score
            }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        return Array(results.prefix(limit))
    }

    private func match(_ entry: Entry, terms: [String]) -> DocSearchResult? {
        var score = 0
        var weakest = DocSearchResult.Field.title
        var titleOnly = true
        for (index, term) in terms.enumerated() {
            let prefix = index == terms.count - 1
            let found: (Set<String>) -> Bool = { words in
                prefix ? words.contains { $0.hasPrefix(term) } : words.contains(term)
            }
            let field: DocSearchResult.Field
            if found(entry.titleWords) {
                field = .title
            } else if entry.parts.contains(where: { found($0.headingWords) }) {
                field = .heading
            } else if found(entry.descriptionWords) {
                field = .description
            } else if entry.parts.contains(where: { found($0.bodyWords) }) {
                field = .body
            } else {
                return nil
            }
            if field != .title, field != .description {
                titleOnly = false
            }
            weakest = min(weakest, field)
            score += [1, 10, 100, 1000][field.rawValue - 1]
        }

        // The part to open at: most terms in its heading, then most terms anywhere in it.
        var best: (part: Part, rank: Int)?
        if !titleOnly {
            for part in entry.parts {
                var rank = 0
                for (index, term) in terms.enumerated() {
                    let prefix = index == terms.count - 1
                    let inHeading = prefix ? part.headingWords.contains { $0.hasPrefix(term) }
                        : part.headingWords.contains(term)
                    let inBody = prefix ? part.bodyWords.contains { $0.hasPrefix(term) } : part.bodyWords.contains(term)
                    rank += (inHeading ? 100 : 0) + (inHeading || inBody ? 1 : 0)
                }
                if rank > (best?.rank ?? 0) {
                    best = (part, rank)
                }
            }
        }
        let part = best?.part
        let snippetSource = part.map { $0.bodyText.isEmpty ? ($0.heading ?? "") : $0.bodyText }
            ?? entry.page.description
        return DocSearchResult(
            pageID: entry.page.id,
            title: entry.page.title,
            section: entry.page.section,
            anchor: part?.anchor,
            heading: part?.heading,
            snippet: Self.snippet(snippetSource, terms: terms),
            field: weakest,
            score: score
        )
    }

    private static func entry(_ page: DocPage) -> Entry {
        var parts: [Part] = [Part(anchor: nil, heading: nil, headingWords: [], bodyWords: [], bodyText: "")]
        var bodies: [[String]] = [[]]
        for block in page.blocks {
            if case let .heading(_, text, anchor) = block {
                parts.append(Part(
                    anchor: anchor, heading: text.plainText, headingWords: Set(DocText.tokens(text.plainText)),
                    bodyWords: [], bodyText: ""
                ))
                bodies.append([])
            } else {
                bodies[bodies.count - 1].append(block.plainText)
            }
        }
        for index in parts.indices {
            let text = bodies[index].joined(separator: "\n")
            parts[index].bodyText = text
            parts[index].bodyWords = Set(DocText.tokens(text))
        }
        return Entry(
            page: page,
            titleWords: Set(DocText.tokens(page.title)),
            // Only a written description: the fallback is the first paragraph, already body text.
            descriptionWords: Set(DocText.tokens(page.frontMatter.description ?? "")),
            parts: parts
        )
    }

    /// About 140 characters of `text` on one line, around the first place a term appears.
    static func snippet(_ text: String, terms: [String], width: Int = 140) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > width else { return line }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        let hit = terms.lazy.compactMap { line.range(of: $0, options: options) }.first
        guard let hit else { return DocText.summary(line, limit: width) }
        let offset = line.distance(from: line.startIndex, to: hit.lowerBound)
        let start = max(0, min(offset - width / 4, line.count - width))
        let startIndex = line.index(line.startIndex, offsetBy: start)
        var window = String(line[startIndex...].prefix(width))
        if start > 0, let space = window.firstIndex(of: " ") {
            window = "…" + window[window.index(after: space)...]
        }
        if start + width < line.count, let space = window.lastIndex(of: " ") {
            window = window[..<space] + "…"
        }
        return window
    }
}
