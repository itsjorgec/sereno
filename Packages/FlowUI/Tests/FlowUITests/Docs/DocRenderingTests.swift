// DocRenderingTests — the pure parts of the Docs renderer (D-176 to D-178, ADR 0043 §9): page links become in-process
// markers, `https` links keep their address and get the external mark, repository files outside the docs root read
// "(in Sereno's source)" with no link, other schemes are plain text, the search words are semibold, JSON colours, the
// image size limit, and every page of the real tree renders without a link the renderer cannot place.

import DocsKit
@testable import FlowUI
import Foundation
import ImageIO
import Testing

struct DocRenderingTests {
    private static func inline(_ markdown: String, page: String = "templates") -> DocInline {
        let parsed = DocPage(path: page + ".md", source: markdown)
        guard case let .paragraph(inline)? = parsed.blocks.first else { return DocInline() }
        return inline
    }

    private static func text(_ pieces: [DocInlineRendering.Piece]) -> String {
        pieces.map { piece in
            switch piece {
            case let .text(attributed): String(attributed.characters)
            case .externalMark: "↗"
            }
        }.joined()
    }

    @Test("a page link is an in-process marker that resolves to its DocLink")
    func pageLink() throws {
        let rendered = DocInlineRendering.pieces(Self.inline("See [Delay](actions/delay.md#until) now."))
        #expect(Self.text(rendered.pieces) == "See Delay now.")
        #expect(rendered.links.count == 1)
        guard case let .text(attributed)? = rendered.pieces.first else {
            Issue.record("no text")
            return
        }
        let url = try #require(attributed.runs.compactMap(\.link).first)
        #expect(url.scheme == DocInlineRendering.internalScheme)
        let link = try #require(DocInlineRendering.internalLink(url, in: rendered.links))
        #expect(link.target == .page(id: "actions/delay", anchor: "until"))
        #expect(try DocInlineRendering
            .internalLink(#require(URL(string: "https://example.com")), in: rendered.links) == nil)
    }

    @Test("an https link keeps its address and is followed by the external mark")
    func externalLink() throws {
        let inline = Self.inline("Read [the docs](https://example.com/a) here.")
        let rendered = DocInlineRendering.pieces(inline)
        #expect(Self.text(rendered.pieces) == "Read the docs↗ here.")
        #expect(rendered.links.isEmpty)
        guard case let .text(attributed)? = rendered.pieces.first else {
            Issue.record("no text")
            return
        }
        #expect(try attributed.runs.compactMap(\.link) == [#require(URL(string: "https://example.com/a"))])
        #expect(DocInlineRendering.externalCount(inline) == 1)
    }

    @Test("a repository file outside Docs is plain text with (in Sereno's source); other schemes are plain")
    func sourceAndRejected() {
        let source = DocInlineRendering.pieces(Self.inline("See [ADR 0042](../adr/0042-run-command.md)."))
        #expect(Self.text(source.pieces) == "See ADR 0042 (in Sereno's source).")
        let rejected = DocInlineRendering.pieces(Self.inline("Run [this](javascript:alert(1)) or [that](http://x.y)."))
        #expect(Self.text(rejected.pieces) == "Run this or that.")
        for piece in source.pieces + rejected.pieces {
            if case let .text(attributed) = piece {
                #expect(attributed.runs.allSatisfy { $0.link == nil })
            }
        }
    }

    @Test("a disguised link shows its real address")
    func disguised() {
        let rendered = DocInlineRendering.pieces(Self.inline("[www.apple.com](https://evil.example.net/x)"))
        #expect(Self.text(rendered.pieces).contains("evil.example.net"))
    }

    @Test("example links are named for their cards, once each")
    func exampleLinks() {
        let inline = Self.inline(
            "[A](../../../.claude/skills/sereno-flows/references/examples/a.flow.json) and "
                + "[A again](../../../.claude/skills/sereno-flows/references/examples/a.flow.json)",
            page: "getting-started/x"
        )
        #expect(DocInlineRendering.exampleNames(inline) == ["a.flow.json"])
    }

    @Test("search words are semibold in the result title")
    func emphasis() {
        let title = DocsSearchText.emphasised("Send to Flow", query: "flo")
        let strong = title.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }
        #expect(strong.map { String(title[$0.range].characters) } == ["Flo"])
    }

    @Test("JSON colours keep every character")
    func json() {
        let text = "{ \"a\": [1, -2.5e3, true, null, \"s\\\"x\"] }"
        let highlighted = DocJSONHighlighter.highlight(text)
        #expect(String(highlighted.characters) == text)
        #expect(highlighted.runs.count > 5)
    }

    @Test("images over 4,096 px a side, or without a size, do not load")
    func imageLimit() {
        let fits = DocImageView.fitsLimit([kCGImagePropertyPixelWidth: 4096, kCGImagePropertyPixelHeight: 10])
        let tooWide = DocImageView.fitsLimit([kCGImagePropertyPixelWidth: 4097, kCGImagePropertyPixelHeight: 10])
        let noSize = DocImageView.fitsLimit([:])
        let noProperties = DocImageView.fitsLimit(nil)
        #expect(fits)
        #expect(!tooWide)
        #expect(!noSize)
        #expect(!noProperties)
    }

    @Test("callouts start with their kind and use the D-177 colours' symbols")
    func callouts() {
        #expect(DocCalloutKind.allCases.map(\.title) == ["Note", "Tip", "Important", "Warning", "Caution"])
        #expect(DocCalloutView.symbol(.warning) == "exclamationmark.triangle")
    }

    @Test("every link on the real pages renders: page links resolve or show not-found, none is dropped")
    func realPages() throws {
        let library = try DocsTestSupport.library()
        for page in library.pages {
            for block in page.blocks.flatMap(\.flattened) {
                for inline in block.inlines {
                    let rendered = DocInlineRendering.pieces(inline)
                    #expect(Self.text(rendered.pieces).count >= inline.plainText.count, "\(page.id)")
                    for link in rendered.links {
                        #expect(library.resolve(link.target, from: page) != nil, "\(page.id): \(link.destination)")
                    }
                }
            }
        }
    }
}
