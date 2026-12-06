import Foundation

/// One Help page: a `.md` file under the docs root, parsed (ADR 0043 §1, §3, §4).
public struct DocPage: Sendable, Hashable, Identifiable {
    /// The path relative to the root without `.md` (`actions/http-request`, `run-command`).
    public let id: String
    /// The path relative to the root, with `.md`.
    public let path: String
    public let title: String
    public let description: String
    public let section: String
    public let order: Int?
    public let aliases: [String]
    public let hidden: Bool
    /// The front matter as read (fallbacks not applied).
    public let frontMatter: DocFrontMatter
    public let frontMatterIssues: [DocFrontMatterIssue]
    /// Whether the title came from front matter or a `#` heading rather than the file name.
    public let hasExplicitTitle: Bool
    public let blocks: [DocBlock]
    public let anchors: [DocAnchor]
    /// The page's Markdown without front matter and without HTML comments (what `read_doc` returns, ADR 0043 §8).
    public let markdown: String

    public init(path: String, source: String) {
        self.path = path
        id = path.hasSuffix(".md") ? String(path.dropLast(3)) : path
        let parsed = DocFrontMatterParser.parse(source)
        frontMatter = parsed.frontMatter
        frontMatterIssues = parsed.issues
        let result = DocMarkdown.parse(parsed.body, pageID: id)
        blocks = result.blocks
        anchors = result.anchors
        markdown = DocText.removingHTMLComments(parsed.body).trimmingCharacters(in: .newlines) + "\n"

        let firstH1 = result.blocks.lazy.compactMap { block -> String? in
            if case let .heading(1, text, _) = block {
                return text.plainText
            }
            return nil
        }.first
        let explicit = frontMatter.title ?? firstH1
        hasExplicitTitle = explicit.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
        title = hasExplicitTitle ? (explicit ?? "") : DocText.humanise((id as NSString).lastPathComponent)

        let firstParagraph = result.blocks.lazy.compactMap { block -> String? in
            if case let .paragraph(inline) = block, !inline.isEmpty {
                return inline.plainText
            }
            return nil
        }.first
        description = frontMatter.description ?? DocText.summary(firstParagraph ?? "", limit: 160)

        if let section = frontMatter.section {
            self.section = section
        } else if id.contains("/"), let folder = id.split(separator: "/").first {
            section = DocText.humanise(String(folder))
        } else {
            section = DocsLibrary.rootSection
        }
        order = frontMatter.order
        aliases = frontMatter.aliases
        hidden = frontMatter.hidden
    }

    /// Every link on the page, in document order.
    public var links: [DocLink] {
        blocks.flatMap(\.flattened).flatMap(\.inlines).flatMap(\.runs).compactMap(\.link)
    }

    /// Every image on the page with its alt text: image blocks and inline images.
    public var images: [(source: DocImageSource, alt: String)] {
        blocks.flatMap(\.flattened).flatMap { block -> [(source: DocImageSource, alt: String)] in
            if case let .image(source, alt) = block {
                return [(source, alt)]
            }
            return block.inlines.flatMap(\.runs).compactMap { run in run.image.map { ($0, run.text) } }
        }
    }

    /// Every `json sereno-example` block's text.
    public var examples: [String] {
        blocks.flatMap(\.flattened).compactMap { block in
            if case let .example(json) = block {
                return json
            }
            return nil
        }
    }

    public static func == (lhs: DocPage, rhs: DocPage) -> Bool {
        lhs.path == rhs.path && lhs.markdown == rhs.markdown && lhs.frontMatter == rhs.frontMatter
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(path)
        hasher.combine(markdown)
    }
}

/// Small text helpers shared by the page, the library and the index.
enum DocText {
    /// `getting-started` → `Getting started`.
    static func humanise(_ name: String) -> String {
        let spaced = name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        guard let first = spaced.first else { return spaced }
        return first.uppercased() + spaced.dropFirst()
    }

    /// Collapses whitespace and cuts at a word boundary, adding `…`.
    static func summary(_ text: String, limit: Int) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        let cut = collapsed.prefix(limit - 1)
        let trimmed = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return trimmed.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) + "…"
    }

    /// Removes `<!-- … -->` outside fenced code; a line left blank by a comment that filled it disappears.
    static func removingHTMLComments(_ markdown: String) -> String {
        var out: [String] = []
        var fence: String?
        var inComment = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inComment {
                if let open = fence {
                    if trimmed.hasPrefix(open) {
                        fence = nil
                    }
                    out.append(line)
                    continue
                }
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    fence = String(trimmed.prefix(3))
                    out.append(line)
                    continue
                }
            }
            var kept = ""
            var rest = Substring(line)
            var touched = inComment
            while !rest.isEmpty {
                if inComment {
                    guard let close = rest.range(of: "-->") else {
                        rest = ""
                        break
                    }
                    rest = rest[close.upperBound...]
                    inComment = false
                } else if let open = rest.range(of: "<!--") {
                    kept += rest[..<open.lowerBound]
                    rest = rest[open.upperBound...]
                    inComment = true
                    touched = true
                } else {
                    kept += rest
                    rest = ""
                }
            }
            if touched, kept.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }
            out.append(kept)
        }
        return out.joined(separator: "\n")
    }

    /// Destinations of images written with empty alt text (`![](x.png)`), outside fenced code. Foundation's parser
    /// drops such an image without a trace, so the drift check reads the source for them.
    static func imagesWithoutAlt(in markdown: String) -> [String] {
        var fence: String?
        var prose: [String] = []
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(open) {
                    fence = nil
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = String(trimmed.prefix(3))
            } else {
                prose.append(line)
            }
        }
        let text = prose.joined(separator: "\n")
        guard let regex = try? NSRegularExpression(pattern: #"!\[\s*\]\(\s*<?([^)\s>]*)"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// Lower-cased, diacritics removed: the form search compares.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// Folded words: runs of letters and digits.
    static func tokens(_ text: String) -> [String] {
        fold(text).split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
}
