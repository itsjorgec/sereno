@testable import DocsKit
import Foundation
import Testing

@Suite("Markdown to blocks (ADR 0043 §4)")
struct MarkdownTests {
    @Test func everyBlockKind() {
        let parsed = blocks("""
        # Title

        Text with *em*, **strong**, `code` and ~~gone~~.

        1. one
        2. two

        - a

        > quoted

        ```swift
        let x = 1
        ```

        | Left | Right |
        |:--|--:|
        | 1 | `a \\| b` |

        ---

        ![Alt words](images/a.png)
        """)
        guard parsed.count == 9 else {
            Issue.record("expected 9 blocks, got \(parsed.count): \(parsed)")
            return
        }
        #expect(parsed[0] == .heading(level: 1, text: DocInline(plain: "Title"), anchor: "title"))
        guard case let .paragraph(inline) = parsed[1] else {
            Issue.record("not a paragraph")
            return
        }
        #expect(inline.plainText == "Text with em, strong, code and gone.")
        #expect(inline.runs.first { $0.text == "em" }?.style == .emphasis)
        #expect(inline.runs.first { $0.text == "strong" }?.style == .strong)
        #expect(inline.runs.first { $0.text == "code" }?.style == .code)
        #expect(inline.runs.first { $0.text == "gone" }?.style == .strikethrough)
        #expect(parsed[2] == .list(ordered: true, start: 1, items: [
            [.paragraph(DocInline(plain: "one"))], [.paragraph(DocInline(plain: "two"))],
        ]))
        #expect(parsed[3] == .list(ordered: false, start: 1, items: [[.paragraph(DocInline(plain: "a"))]]))
        #expect(parsed[4] == .quote([.paragraph(DocInline(plain: "quoted"))]))
        #expect(parsed[5] == .code(language: "swift", flags: [], text: "let x = 1"))
        guard case let .table(header, rows, alignments) = parsed[6] else {
            Issue.record("not a table")
            return
        }
        #expect(header.map(\.plainText) == ["Left", "Right"])
        #expect(rows.map { $0.map(\.plainText) } == [["1", "a | b"]])
        #expect(alignments == [.left, .right])
        #expect(parsed[7] == .rule)
        #expect(parsed[8] == .image(source: .bundled(path: "images/a.png"), alt: "Alt words"))
    }

    @Test func nestedListsKeepStructureAndStart() {
        let parsed = blocks("""
        3. three
           - inner a
           - inner b

           a second paragraph
        4. four
           ```json
           {"a": 1}
           ```
        """)
        #expect(parsed == [.list(ordered: true, start: 3, items: [
            [
                .paragraph(DocInline(plain: "three")),
                .list(ordered: false, start: 1, items: [
                    [.paragraph(DocInline(plain: "inner a"))], [.paragraph(DocInline(plain: "inner b"))],
                ]),
                .paragraph(DocInline(plain: "a second paragraph")),
            ],
            [.paragraph(DocInline(plain: "four")), .code(language: "json", flags: [], text: "{\"a\": 1}")],
        ])])
    }

    @Test func serenoExampleIsItsOwnBlockAndOtherFlagsStayCode() {
        let parsed = blocks("""
        ```json sereno-example
        {"format": "sereno.flow"}
        ```

        ```zsh title=setup
        echo hi
        ```

        ```
        plain
        ```
        """)
        #expect(parsed == [
            .example(json: "{\"format\": \"sereno.flow\"}"),
            .code(language: "zsh", flags: ["title=setup"], text: "echo hi"),
            .code(language: nil, flags: [], text: "plain"),
        ])
    }

    @Test(arguments: DocCalloutKind.allCases)
    func githubAlertsBecomeCallouts(kind: DocCalloutKind) {
        let parsed = blocks("> [!\(kind.rawValue)]\n> Mind the **gap**.\n>\n> Second.")
        guard case let .callout(found, inner) = parsed.first else {
            Issue.record("not a callout: \(parsed)")
            return
        }
        #expect(found == kind)
        #expect(inner.map(\.plainText) == ["Mind the gap.", "Second."])
    }

    @Test func otherQuotesStayQuotes() {
        for markdown in ["> [!NOPE]\n> text", "> [!NOTE] same line", "> [!note]x"] {
            guard case let .quote(inner)? = blocks(markdown).first else {
                Issue.record("\(markdown) is not a quote")
                continue
            }
            #expect(inner.first?.plainText.hasPrefix("[!") == true)
        }
        #expect(blocks("> [!NOTE]") == [.callout(kind: .note, blocks: [])])
    }

    @Test func anchorsFollowGitHubAndRepeatsAreNumbered() {
        let result = DocMarkdown.parse("""
        # Part 1 — Google Cloud, once
        ## Error codes in run history
        ## `flag <flag>` option
        ## Résumé & café
        ## Twice
        ## Twice
        ## Twice
        """, pageID: "p")
        #expect(result.anchors.map(\.anchor) == [
            "part-1--google-cloud-once",
            "error-codes-in-run-history",
            "flag-flag-option",
            "résumé--café",
            "twice", "twice-1", "twice-2",
        ])
        #expect(result.anchors.map(\.level) == [1, 2, 2, 2, 2, 2, 2])
        #expect(result.anchors[2].title == "flag <flag> option")
    }

    @Test func rawHTMLIsDropped() {
        let parsed = blocks("""
        Before <b>bold</b> after <!-- note --> end.

        <!-- a maintainer
        note -->

        <div><script>alert(1)</script></div>

        Last.
        """)
        #expect(parsed.map(\.plainText) == ["Before bold after  end.", "Last."])
        #expect(DocText.removingHTMLComments("a\n<!-- x\ny -->\nb <!-- z --> c\n```\n<!-- kept -->\n```")
            == "a\nb  c\n```\n<!-- kept -->\n```")
    }

    @Test func linkSchemes() throws {
        func target(_ destination: String, page: String = "actions/delay") -> DocLinkTarget {
            DocLinks.target(of: destination, onPage: page)
        }
        #expect(try target("https://example.com/a") == .external(#require(URL(string: "https://example.com/a"))))
        #expect(try target("HTTPS://example.com") == .external(#require(URL(string: "HTTPS://example.com"))))
        #expect(target("http://example.com") == .rejected(.scheme("http")))
        #expect(target("file:///etc/passwd") == .rejected(.scheme("file")))
        #expect(target("javascript:alert(1)") == .rejected(.scheme("javascript")))
        #expect(target("data:text/html,hi") == .rejected(.scheme("data")))
        #expect(target("mailto:a@b.c") == .rejected(.scheme("mailto")))
        #expect(target("sereno://open") == .rejected(.scheme("sereno")))
        #expect(target("https://") == .rejected(.unparseable))
        #expect(target("") == .rejected(.empty))
        #expect(target("/docs/x.md") == .rejected(.absolutePath))
        #expect(target("#until") == .anchor("until"))
        #expect(target("notify.md") == .page(id: "actions/notify", anchor: nil))
        #expect(target("../index.md#start") == .page(id: "index", anchor: "start"))
        #expect(target("./sub/x.md") == .page(id: "actions/sub/x", anchor: nil))
        #expect(target("../images/a.png") == .rejected(.notAPage))
        #expect(target("../") == .rejected(.notAPage))
        #expect(target("../../adr/0042-run-command.md") == .source(path: "docs/adr/0042-run-command.md", anchor: nil))
        #expect(target("../DESIGN.md#keys", page: "run-command") == .source(path: "docs/DESIGN.md", anchor: "keys"))
        #expect(target("../../.claude/skills/sereno-flows/references/examples/isp-speed-sample.flow.json", page: "x")
            == .example(name: "isp-speed-sample.flow.json"))
        #expect(target("../../../../outside.md") == .rejected(.outsideRepository))
        #expect(target("my%20page.md", page: "x") == .page(id: "my page", anchor: nil))
    }

    @Test func linksInTextCarryTheirTarget() throws {
        let parsed = blocks("See [Delay](actions/delay.md#until) and <https://example.com>.", page: "index")
        guard case let .paragraph(inline) = parsed.first else {
            Issue.record("not a paragraph")
            return
        }
        let links = inline.runs.compactMap(\.link)
        #expect(try links.map(\.target) == [
            .page(id: "actions/delay", anchor: "until"), .external(#require(URL(string: "https://example.com"))),
        ])
        let attributed = inline.attributedString
        let attributedLinks = attributed.runs.compactMap(\.link)
        #expect(try attributedLinks == [#require(URL(string: "https://example.com"))], "only https lands in .link")
        #expect(attributed.runs.compactMap { $0[DocLinkAttribute.self] }.count == 2)
    }

    @Test func textCannotDisguiseWhereALinkGoes() {
        func shown(_ markdown: String) -> String? {
            guard case let .paragraph(inline)? = blocks(markdown).first,
                  let run = inline.runs.first(where: { $0.link != nil }) else { return nil }
            return "\(run.text) \(run.link?.disguised ?? false)"
        }
        #expect(shown("[https://apple.com](https://evil.example/x)") == "https://evil.example/x true")
        #expect(shown("[www.apple.com](https://evil.example)") == "https://evil.example true")
        #expect(shown("[**paypal.com**](https://evil.example)") == "https://evil.example true")
        #expect(shown("[apple.com](https://www.apple.com/mac)") == "apple.com false")
        #expect(shown("[Node.js](https://nodejs.org)") == "Node.js false")
        #expect(shown("[Apple's site](https://evil.example)") == "Apple's site false")
    }

    @Test func imagesStayInsideTheRoot() {
        func source(_ destination: String, page: String = "getting-started/first") -> DocImageSource {
            DocLinks.imageSource(of: destination, onPage: page)
        }
        #expect(source("../images/first/a.png") == .bundled(path: "images/first/a.png"))
        #expect(source("x.JPG") == .bundled(path: "getting-started/x.JPG"))
        #expect(source("https://example.com/a.png") == .rejected(
            destination: "https://example.com/a.png",
            reason: .remote
        ))
        #expect(source("//example.com/a.png") == .rejected(destination: "//example.com/a.png", reason: .remote))
        #expect(source("file:///a.png") == .rejected(destination: "file:///a.png", reason: .remote))
        #expect(source("../../../a.png") == .rejected(destination: "../../../a.png", reason: .outsideRoot))
        #expect(source("/a.png") == .rejected(destination: "/a.png", reason: .outsideRoot))
        #expect(source("a.svg") == .rejected(destination: "a.svg", reason: .unsupportedType))
        #expect(source("a.png?x=1") == .rejected(destination: "a.png?x=1", reason: .unparseable))
        // An inline image keeps its alt text as the run's text.
        guard case let .paragraph(inline)? = blocks("Look: ![a lamp](lamp.png) here").first else {
            Issue.record("not a paragraph")
            return
        }
        #expect(inline.runs.contains { $0.image == .bundled(path: "lamp.png") && $0.text == "a lamp" })
    }

    @Test func limitsRenderTheExcessAsPlainText() {
        // Nesting deeper than the limit.
        let deep = (0 ..< 20).map { String(repeating: "  ", count: $0) + "- level \($0)" }.joined(separator: "\n")
        let parsed = blocks(deep)
        func depth(_ block: DocBlock) -> Int {
            if case let .list(_, _, items) = block {
                return 1 + (items.flatMap(\.self).map(depth).max() ?? 0)
            }
            return 0
        }
        #expect(depth(parsed[0]) <= DocMarkdown.maximumNesting / 2 + 1)
        #expect(parsed.flatMap(\.flattened).map(\.plainText).joined().contains("level 19"))

        // A table wider than the limit.
        let columns = DocMarkdown.maximumTableColumns + 1
        let wide = (0 ..< columns).map { "| c\($0) " }.joined() + "|\n" + String(repeating: "|---", count: columns)
            + "|\n" + (0 ..< columns).map { "| v\($0) " }.joined() + "|"
        guard case let .code(nil, [], text)? = blocks(wide).first else {
            Issue.record("a too-wide table is not plain text")
            return
        }
        #expect(text.contains("c20") && text.contains("v20"))

        // A page over the size limit.
        let line = String(repeating: "x", count: 99) + "\n"
        let big = String(repeating: line, count: DocMarkdown.maximumPageBytes / 100 + 10)
        let bigBlocks = blocks("# Big\n\n" + big)
        #expect(bigBlocks.first == .heading(level: 1, text: DocInline(plain: "Big"), anchor: "big"))
        #expect(bigBlocks.map(\.plainText).joined().count >= big.count - 200, "nothing is thrown away")
    }
}
