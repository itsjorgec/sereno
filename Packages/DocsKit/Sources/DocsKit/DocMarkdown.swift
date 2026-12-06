import Foundation

/// Markdown to ``DocBlock``s, on Foundation's own GitHub-flavoured parser (`AttributedString(markdown:)` with
/// `interpretedSyntax: .full`; ADR 0043 §4). The runs' `PresentationIntent` gives the block tree and their inline
/// attributes the styling; DocsKit folds them into its own value tree and keeps nothing else.
///
/// Raw HTML is never interpreted: HTML blocks and inline HTML (comments included) are dropped. A page is never thrown
/// away for being odd: past the limits below the excess renders as plain text.
public enum DocMarkdown {
    /// Bytes of Markdown parsed as Markdown; the rest of a longer page is one plain paragraph.
    public static let maximumPageBytes = 512 * 1024
    /// Containers (lists, items, quotes) nested deeper than this render as plain text.
    public static let maximumNesting = 16
    /// A table wider than this renders as plain text (a code block of its rows).
    public static let maximumTableColumns = 20

    public struct Result: Sendable, Hashable {
        public var blocks: [DocBlock]
        /// Every heading, in document order, with its unique anchor.
        public var anchors: [DocAnchor]
    }

    /// Parses `markdown` (a page body, front matter already removed) written on the page with id `pageID`, which
    /// relative links and images resolve against.
    public static func parse(_ markdown: String, pageID: String) -> Result {
        var head = markdown
        var overflow: String?
        if markdown.utf8.count > maximumPageBytes {
            let utf8 = Array(markdown.utf8)
            var cut = maximumPageBytes
            while cut > 0, utf8[cut - 1] != UInt8(ascii: "\n") {
                cut -= 1
            }
            if cut == 0 {
                cut = maximumPageBytes
            }
            while cut > 0, utf8[cut] & 0xC0 == 0x80 {
                cut -= 1
            }
            // The cut sits on a character boundary, so both halves are valid UTF-8.
            head = String(bytes: utf8[..<cut], encoding: .utf8) ?? markdown
            overflow = String(bytes: utf8[cut...], encoding: .utf8)
        }
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        let attributed = (try? AttributedString(markdown: head, options: options)) ?? AttributedString(head)
        let root = buildTree(attributed)
        var folder = Folder(pageID: pageID)
        var blocks = root.children.flatMap { folder.blocks(for: $0, depth: 0) }
        if let overflow, !overflow.isEmpty {
            blocks.append(.paragraph(DocInline(plain: overflow)))
        }
        return Result(blocks: blocks, anchors: folder.anchors)
    }

    // MARK: - Runs to a tree

    /// One `PresentationIntent` component, with the runs that sit directly in it.
    private final class Node {
        let kind: PresentationIntent.Kind?
        var children: [Node] = []
        var pieces: [Piece] = []

        init(kind: PresentationIntent.Kind?) {
            self.kind = kind
        }
    }

    private struct Piece {
        var text: String
        var intent: InlinePresentationIntent
        var link: URL?
        var image: URL?
    }

    private static func buildTree(_ attributed: AttributedString) -> Node {
        let root = Node(kind: nil)
        var byIdentity: [Int: Node] = [:]
        for run in attributed.runs {
            let intent = run.inlinePresentationIntent ?? []
            // HTML is dropped, comments included (maintainer notes hide this way).
            if intent.contains(.blockHTML) || intent.contains(.inlineHTML) {
                continue
            }
            guard let presentation = run.presentationIntent else { continue }
            var parent = root
            for component in presentation.components.reversed() {
                if let existing = byIdentity[component.identity] {
                    parent = existing
                } else {
                    let node = Node(kind: component.kind)
                    parent.children.append(node)
                    byIdentity[component.identity] = node
                    parent = node
                }
            }
            parent.pieces.append(Piece(
                text: String(attributed[run.range].characters),
                intent: intent,
                link: run.link,
                image: run.imageURL
            ))
        }
        return root
    }

    // MARK: - Tree to blocks

    private struct Folder {
        let pageID: String
        var slugger = DocAnchorSlugger()
        var anchors: [DocAnchor] = []

        init(pageID: String) {
            self.pageID = pageID
        }

        // One case per PresentationIntent kind; splitting the switch would only scatter it.
        // swiftlint:disable:next cyclomatic_complexity
        mutating func blocks(for node: Node, depth: Int) -> [DocBlock] {
            guard let kind = node.kind else { return node.children.flatMap { blocks(for: $0, depth: depth) } }
            if depth > DocMarkdown.maximumNesting {
                let text = plainText(of: node)
                return text.isEmpty ? [] : [.paragraph(DocInline(plain: text))]
            }
            switch kind {
            case .paragraph:
                let inline = inline(node.pieces)
                if inline.runs.isEmpty {
                    return []
                }
                let visible = inline.runs.filter { $0.image != nil || !$0.text.trimmingCharacters(in: .whitespaces)
                    .isEmpty
                }
                if visible.count == 1, let image = visible[0].image {
                    return [.image(source: image, alt: visible[0].text)]
                }
                return [.paragraph(inline)]
            case let .header(level):
                let text = inline(node.pieces)
                let anchor = slugger.anchor(for: text.plainText)
                anchors.append(DocAnchor(anchor: anchor, title: text.plainText, level: level))
                return [.heading(level: level, text: text, anchor: anchor)]
            case .orderedList, .unorderedList:
                var start = 1
                if case let .listItem(ordinal)? = node.children.first?.kind, kind == .orderedList {
                    start = ordinal
                }
                let items = node.children.map { item in
                    item.children.flatMap { blocks(for: $0, depth: depth + 2) }
                }
                return [.list(ordered: kind == .orderedList, start: start, items: items)]
            case .listItem:
                return node.children.flatMap { blocks(for: $0, depth: depth + 1) }
            case .blockQuote:
                return [quote(node.children.flatMap { blocks(for: $0, depth: depth + 1) })]
            case let .codeBlock(hint):
                var text = node.pieces.map(\.text).joined()
                if text.hasSuffix("\n") {
                    text.removeLast()
                }
                let words = (hint ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
                let language = words.first
                let flags = Array(words.dropFirst())
                if language == "json", flags.contains("sereno-example") {
                    return [.example(json: text)]
                }
                return [.code(language: language, flags: flags, text: text)]
            case .thematicBreak:
                return [.rule]
            case let .table(columns):
                return [table(node, columns: columns)]
            default:
                // Table rows and cells only occur inside a table; anything Foundation adds later reads as text.
                let text = plainText(of: node)
                return text.isEmpty ? [] : [.paragraph(DocInline(plain: text))]
            }
        }

        /// A block quote, or a GitHub alert when its first line is `[!KIND]`.
        private func quote(_ children: [DocBlock]) -> DocBlock {
            guard case let .paragraph(first)? = children.first, let firstRun = first.runs.first,
                  firstRun.link == nil, firstRun.image == nil, firstRun.style.isEmpty
            else { return .quote(children) }
            let text = firstRun.text
            guard text.hasPrefix("[!"), let close = text.firstIndex(of: "]"),
                  let kind = DocCalloutKind(rawValue: text[text.index(text.startIndex, offsetBy: 2) ..< close]
                      .uppercased())
            else { return .quote(children) }
            let rest = text[text.index(after: close)...]
            guard rest.allSatisfy(\.isWhitespace) else { return .quote(children) }
            var runs = Array(first.runs.dropFirst())
            while let lead = runs.first, lead.image == nil, lead.text.allSatisfy(\.isWhitespace) {
                runs.removeFirst()
            }
            var blocks = Array(children.dropFirst())
            if !runs.isEmpty {
                blocks.insert(.paragraph(DocInline(runs)), at: 0)
            }
            return .callout(kind: kind, blocks: blocks)
        }

        private func table(_ node: Node, columns: [PresentationIntent.TableColumn]) -> DocBlock {
            var header: [DocInline] = []
            var rows: [[DocInline]] = []
            for row in node.children {
                var cells = Array(repeating: DocInline(), count: columns.count)
                for cell in row.children {
                    guard case let .tableCell(column)? = cell.kind, column < cells.count else { continue }
                    cells[column] = inline(cell.pieces)
                }
                if row.kind == .tableHeaderRow {
                    header = cells
                } else {
                    rows.append(cells)
                }
            }
            if columns.count > DocMarkdown.maximumTableColumns {
                let text = ([header] + rows).map { $0.map(\.plainText).joined(separator: " | ") }
                    .joined(separator: "\n")
                return .code(language: nil, flags: [], text: text)
            }
            let alignments: [DocTableAlignment] = columns.map {
                switch $0.alignment {
                case .left: .left
                case .center: .center
                case .right: .right
                @unknown default: .none
                }
            }
            return .table(header: header, rows: rows, alignments: alignments)
        }

        private func inline(_ pieces: [Piece]) -> DocInline {
            var runs: [DocRun] = []
            for piece in pieces {
                var style: DocInlineStyle = []
                if piece.intent.contains(.emphasized) {
                    style.insert(.emphasis)
                }
                if piece.intent.contains(.stronglyEmphasized) {
                    style.insert(.strong)
                }
                if piece.intent.contains(.code) {
                    style.insert(.code)
                }
                if piece.intent.contains(.strikethrough) {
                    style.insert(.strikethrough)
                }
                let link = piece.link.map { url in
                    let destination = url.relativeString
                    return DocLink(destination: destination, target: DocLinks.target(of: destination, onPage: pageID))
                }
                let image = piece.image.map { DocLinks.imageSource(of: $0.relativeString, onPage: pageID) }
                runs.append(DocRun(text: piece.text, style: style, link: link, image: image))
            }
            return DocInline(undisguised(runs))
        }

        /// Replaces the visible text of an external link that reads as an address on another host with the target.
        private func undisguised(_ runs: [DocRun]) -> [DocRun] {
            var out: [DocRun] = []
            var index = 0
            while index < runs.count {
                guard let link = runs[index].link else {
                    out.append(runs[index])
                    index += 1
                    continue
                }
                var end = index
                while end + 1 < runs.count, runs[end + 1].link == link {
                    end += 1
                }
                let group = runs[index ... end]
                if case let .external(url) = link.target,
                   DocLinks.disguises(text: group.map(\.text).joined(), target: url)
                {
                    var shown = link
                    shown.disguised = true
                    out.append(DocRun(text: url.absoluteString, style: group.first?.style ?? [], link: shown))
                } else {
                    out.append(contentsOf: group)
                }
                index = end + 1
            }
            return out
        }

        private func plainText(of node: Node) -> String {
            let own = node.pieces.map(\.text).joined()
            let children = node.children.map { plainText(of: $0) }.filter { !$0.isEmpty }
            return ([own].filter { !$0.isEmpty } + children).joined(separator: "\n")
        }
    }
}
