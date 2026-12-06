// MCPTools+Docs — `list_docs` and `read_doc` (ADR 0043 §8, amending ADR 0039 §4: tools twelve and thirteen).
// Read-only over the bundled Docs pages (`MCPDocs`, DocsKit). The pages carry no user data, so nothing is redacted;
// a page's text is data for the assistant, never the user's instruction.

import DocsKit
import FlowEngine
import Foundation

extension MCPTools {
    /// The longest `query` `list_docs` accepts.
    static let docsQueryLimit = 200
    /// The most results a `list_docs` search returns.
    static let docsSearchLimit = 20
    /// `read_doc` cuts `markdown` past this many UTF-8 bytes and sets `truncated`.
    static let docsMarkdownLimit = 256 * 1024
    /// How many close ids or anchors an unknown one names.
    static let docsSuggestionLimit = 5

    static func listDocs(_ docs: MCPDocs) -> MCPTool {
        MCPTool(
            name: "list_docs",
            title: "List Docs pages",
            description: """
            Sereno's own Docs pages (the Docs section of the app, bundled with this version): what each action \
            does, templates, getting started, setup guides, security. Without query: every page in page-list \
            order with id, title, section and description. With query: a full-text search (every word must match, \
            the last as a prefix), at most 20 results, best first, each with the heading it hit (anchor) and a \
            snippet. Read a page with read_doc using its id (and anchor). For "how do I" or "what does this action \
            do" questions, read the page first and cite its id.
            """,
            inputSchema: MCPTool.schema([
                "section": MCPTool.property(
                    "string", "Only pages of this section (e.g. \"Actions\", \"Getting started\"); case-insensitive."
                ),
                "query": MCPTool.property(
                    "string", "Words to search for, at most 200 characters.", ["maxLength": 200]
                ),
            ]),
            handler: { arguments throws(MCPToolFailure) in
                let section = try arguments.string("section")
                let query = try arguments.string("query")
                let loaded = try await docs.load()
                return try listDocsResult(loaded, section: section, query: query, appVersion: docs.appVersion)
            }
        )
    }

    static func readDoc(_ docs: MCPDocs) -> MCPTool {
        MCPTool(
            name: "read_doc",
            title: "Read a Docs page",
            description: """
            One of Sereno's Docs pages as Markdown (front matter and maintainer comments removed), by id from \
            list_docs (a former id resolves too). With anchor: only that heading and what follows until the next \
            heading of the same or a higher level. Also returns the page's anchors (anchor, title, level), the ids \
            of the pages it links to, and app_version. Over 256 KB the text is cut with truncated: true. An \
            unknown id or anchor is an error naming close ones. A `json sereno-example` block is a whole document \
            you may pass to validate_flow; saving still goes through create_or_update_flow, disabled.
            """,
            inputSchema: MCPTool.schema(
                [
                    "id": MCPTool.property(
                        "string", "The page id, e.g. \"actions/http-request\" or \"run-command\"."
                    ),
                    "anchor": MCPTool.property(
                        "string", "A heading anchor on the page, e.g. \"error-codes\" (from anchors or list_docs)."
                    ),
                ],
                required: ["id"]
            ),
            handler: { arguments throws(MCPToolFailure) in
                guard let rawID = try arguments.string("id") else { throw MCPToolFailure("id is required.") }
                let anchor = try arguments.string("anchor")
                let loaded = try await docs.load()
                return try readDocResult(loaded, id: rawID, anchor: anchor, appVersion: docs.appVersion)
            }
        )
    }

    // MARK: - list_docs

    static func listDocsResult(
        _ loaded: MCPDocs.Loaded,
        section: String?,
        query: String?,
        appVersion: String
    ) throws(MCPToolFailure) -> JSONValue {
        let library = loaded.library
        var sectionName: String?
        if let section = section?.trimmingCharacters(in: .whitespaces), !section.isEmpty {
            guard let match = library.sections.first(where: {
                $0.name.compare(section, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }) else {
                let known = library.sections.map(\.name).joined(separator: ", ")
                throw MCPToolFailure("Unknown section \"\(section)\"; the sections are: \(known).")
            }
            sectionName = match.name
        }
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard trimmedQuery.count <= docsQueryLimit else {
            throw MCPToolFailure("query must be at most \(docsQueryLimit) characters.")
        }

        let entries: [JSONValue] = if trimmedQuery.isEmpty {
            library.sections
                .filter { sectionName == nil || $0.name == sectionName }
                .flatMap(\.pages)
                .map { docEntry($0, anchor: nil, snippet: nil) }
        } else {
            // Search every page, then filter by section, so a section filter still yields up to 20 results.
            loaded.index.search(trimmedQuery, limit: library.pages.count)
                .filter { sectionName == nil || $0.section == sectionName }
                .prefix(docsSearchLimit)
                .compactMap { result in
                    library.page(id: result.pageID).map { docEntry($0, anchor: result.anchor, snippet: result.snippet) }
                }
        }
        return ["docs": .array(entries), "app_version": .string(appVersion)]
    }

    static func docEntry(_ page: DocPage, anchor: String?, snippet: String?) -> JSONValue {
        [
            "id": .string(page.id),
            "title": .string(page.title),
            "section": .string(page.section),
            "description": .string(page.description),
            "anchor": .optional(anchor),
            "snippet": .optional(snippet),
        ]
    }

    // MARK: - read_doc

    static func readDocResult(
        _ loaded: MCPDocs.Loaded,
        id rawID: String,
        anchor rawAnchor: String?,
        appVersion: String
    ) throws(MCPToolFailure) -> JSONValue {
        let library = loaded.library
        var (id, anchor) = normalizedDocID(rawID)
        if let rawAnchor {
            let trimmed = rawAnchor.trimmingCharacters(in: .whitespaces)
            anchor = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        }
        if anchor?.isEmpty == true {
            anchor = nil
        }
        guard !id.isEmpty else { throw MCPToolFailure("id is required.") }
        guard let page = library.page(id: id) else {
            let close = closeDocIDs(to: id, in: loaded)
            let hint = close.isEmpty ? "call list_docs for the page ids"
                : "close ids: \(close.joined(separator: ", "))"
            throw MCPToolFailure(
                "No Docs page \"\(id)\"; \(hint).",
                details: ["suggestions": .array(close.map(JSONValue.string))]
            )
        }

        var markdown = page.markdown
        if let anchor {
            guard let heading = page.anchors.first(where: { $0.anchor == anchor }) else {
                let close = closest(anchor, among: page.anchors.map(\.anchor))
                let hint = close.isEmpty ? "read the page without anchor for its anchors"
                    : "close anchors: \(close.joined(separator: ", "))"
                throw MCPToolFailure(
                    "No heading \"\(anchor)\" on \(page.id); \(hint).",
                    details: ["suggestions": .array(close.map(JSONValue.string))]
                )
            }
            markdown = DocsSectionCut.section(of: page.markdown, anchors: page.anchors, heading: heading)
                ?? page.markdown
        }
        let (text, truncated) = truncatedMarkdown(markdown, limit: docsMarkdownLimit)

        var linked: [String] = []
        for link in page.links {
            guard case .page = link.target, let route = library.resolve(link.target, from: page),
                  route.pageID != page.id, !linked.contains(route.pageID)
            else { continue }
            linked.append(route.pageID)
        }
        return [
            "id": .string(page.id),
            "title": .string(page.title),
            "section": .string(page.section),
            "anchor": .optional(anchor),
            "markdown": .string(text),
            "truncated": .bool(truncated),
            "anchors": .array(page.anchors.map { heading in
                [
                    "anchor": .string(heading.anchor),
                    "title": .string(heading.title),
                    "level": .number(Double(heading.level)),
                ]
            }),
            "links": .array(linked.map(JSONValue.string)),
            "app_version": .string(appVersion),
        ]
    }

    /// Accepts what an assistant may write for an id: `actions/delay`, `actions/delay.md`, `/actions/delay`,
    /// `docs/guides/actions/delay.md`, `actions/delay#until` (the anchor split off).
    static func normalizedDocID(_ raw: String) -> (id: String, anchor: String?) {
        var id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var anchor: String?
        if let hash = id.firstIndex(of: "#") {
            anchor = String(id[id.index(after: hash)...])
            id = String(id[..<hash])
        }
        for prefix in ["./", "/", "docs/guides/", "guides/"] where id.hasPrefix(prefix) {
            id.removeFirst(prefix.count)
        }
        if id.hasSuffix(".md") {
            id.removeLast(3)
        }
        return (id, anchor)
    }

    /// Up to five visible page ids near `id`: by edit distance over the whole id or its last part, then pages the
    /// search finds for its words.
    static func closeDocIDs(to id: String, in loaded: MCPDocs.Loaded) -> [String] {
        let visible = loaded.library.pages.filter { !$0.hidden }.map(\.id)
        var close = closest(id, among: visible)
        if close.count < docsSuggestionLimit {
            let words = id.replacingOccurrences(of: "/", with: " ")
            for result in loaded.index.search(words, limit: docsSuggestionLimit)
                where !close.contains(result.pageID) && close.count < docsSuggestionLimit
            {
                close.append(result.pageID)
            }
        }
        return close
    }

    /// Up to five of `candidates` near `target` (folded, `_` and `-` alike): a containment either way, or an edit
    /// distance of at most a third of the longer length (at least 2). Nearest first.
    static func closest(_ target: String, among candidates: [String]) -> [String] {
        func fold(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: "_", with: "-")
        }
        let wanted = fold(target)
        guard !wanted.isEmpty else { return [] }
        var scored: [(String, Int)] = []
        for candidate in candidates {
            let folded = fold(candidate)
            let last = folded.split(separator: "/").last.map(String.init) ?? folded
            let distance = min(editDistance(wanted, folded), editDistance(wanted, last))
            let contains = folded.contains(wanted) || wanted.contains(last)
            let allowed = max(2, max(wanted.count, last.count) / 3)
            if contains || distance <= allowed {
                scored.append((candidate, contains ? min(distance, 1) : distance))
            }
        }
        return scored.sorted { ($0.1, $0.0) < ($1.1, $1.0) }.prefix(docsSuggestionLimit).map(\.0)
    }

    static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty else { return right.count }
        guard !right.isEmpty else { return left.count }
        var previous = Array(0 ... right.count)
        var current = previous
        for index in 1 ... left.count {
            current[0] = index
            for other in 1 ... right.count {
                let cost = left[index - 1] == right[other - 1] ? 0 : 1
                current[other] = min(previous[other] + 1, current[other - 1] + 1, previous[other - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[right.count]
    }

    /// `markdown` cut to at most `limit` UTF-8 bytes at a line break (a character boundary when one line is longer).
    static func truncatedMarkdown(_ markdown: String, limit: Int) -> (String, Bool) {
        guard markdown.utf8.count > limit else { return (markdown, false) }
        var bytes = 0
        var cut = markdown.startIndex
        var lastLineEnd: String.Index?
        for index in markdown.indices {
            let size = markdown[index].utf8.count
            guard bytes + size <= limit else { break }
            bytes += size
            cut = markdown.index(after: index)
            if markdown[index] == "\n" {
                lastLineEnd = cut
            }
        }
        return (String(markdown[..<(lastLineEnd ?? cut)]), true)
    }
}

/// Cuts a page's Markdown source at a heading: that heading and what follows until the next heading of the same or
/// a higher level (ADR 0043 §8). Headings are found in the source (ATX `#` and setext `===` / `---`, outside fenced
/// code) and matched to the parsed anchors in order.
enum DocsSectionCut {
    struct SourceHeading: Equatable {
        var line: Int
        var level: Int
        var text: String
    }

    static func section(of markdown: String, anchors: [DocAnchor], heading: DocAnchor) -> String? {
        let lines = markdown.components(separatedBy: "\n")
        let headings = sourceHeadings(lines)
        guard let position = matchIndex(of: heading, anchors: anchors, headings: headings) else { return nil }
        let start = headings[position]
        let end = headings[(position + 1)...].first { $0.level <= start.level }?.line ?? lines.count
        return lines[start.line ..< end].joined(separator: "\n").trimmingCharacters(in: .newlines) + "\n"
    }

    /// Which source heading is `heading`: by position when the source headings line up with the parsed anchors
    /// level for level, else the first whose GitHub slug (with `-1`, `-2` for repeats) is the anchor.
    static func matchIndex(of heading: DocAnchor, anchors: [DocAnchor], headings: [SourceHeading]) -> Int? {
        if headings.count == anchors.count, zip(headings, anchors).allSatisfy({ $0.level == $1.level }),
           let index = anchors.firstIndex(of: heading)
        {
            return index
        }
        var used: [String: Int] = [:]
        for (index, source) in headings.enumerated() {
            let base = DocAnchor.slug(plainText(source.text))
            let count = used[base, default: 0]
            used[base] = count + 1
            if (count == 0 ? base : "\(base)-\(count)") == heading.anchor {
                return index
            }
        }
        return nil
    }

    static func sourceHeadings(_ lines: [String]) -> [SourceHeading] {
        var headings: [SourceHeading] = []
        var fence: String?
        for (index, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) {
                    fence = nil
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            guard indent < 4 else { continue }
            if let atx = atxHeading(trimmed) {
                headings.append(SourceHeading(line: index, level: atx.level, text: atx.text))
            } else if index + 1 < lines.count, isParagraphLine(trimmed),
                      let level = setextLevel(lines[index + 1])
            {
                headings.append(SourceHeading(line: index, level: level, text: trimmed))
            }
        }
        return headings
    }

    static func atxHeading(_ trimmed: String) -> (level: Int, text: String)? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1 ... 6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        // A closing run of `#` preceded by a space is not part of the text.
        if let closing = text.range(of: #"\s+#+$"#, options: .regularExpression) {
            text.removeSubrange(closing)
        } else if text.allSatisfy({ $0 == "#" }) {
            text = ""
        }
        return (hashes, text)
    }

    static func setextLevel(_ line: String) -> Int? {
        let indent = line.prefix { $0 == " " }.count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard indent < 4, !trimmed.isEmpty else { return nil }
        if trimmed.allSatisfy({ $0 == "=" }) {
            return 1
        }
        if trimmed.allSatisfy({ $0 == "-" }) {
            return 2
        }
        return nil
    }

    /// A line that can be a setext heading's text: not blank and not another block's opener.
    static func isParagraphLine(_ trimmed: String) -> Bool {
        guard let first = trimmed.first else { return false }
        if "#>|".contains(first) || trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            return false
        }
        if trimmed.allSatisfy({ $0 == "-" || $0 == "=" || $0 == " " }) {
            return false
        }
        return trimmed.range(of: #"^\d+[.)]\s"#, options: .regularExpression) == nil
    }

    /// A heading's source text without inline markup: code ticks, emphasis marks, link and image syntax.
    static func plainText(_ text: String) -> String {
        var out = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        out.removeAll { $0 == "`" || $0 == "*" || $0 == "~" }
        return out
    }
}
