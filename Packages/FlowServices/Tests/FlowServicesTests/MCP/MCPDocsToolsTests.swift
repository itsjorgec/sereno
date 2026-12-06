// MCPDocsToolsTests — `list_docs` and `read_doc` (ADR 0043 §8, §10 "MCP"): schemas, the list over a fixture root and
// over the repository's real `docs/guides`, search, read by id and alias, the anchor cut, unknown ids and anchors
// with close suggestions, hidden pages, the 256 KB cut, the lazy single load and a build without the folder.

import DocsKit
import FlowEngine
@testable import FlowServices
import Foundation
import Testing

/// A docs root written to a temporary folder, removed by ``remove()``.
struct DocsFixture {
    let root: URL

    static let pages: [String: String] = [
        "start-here.md": """
        ---
        title: Start here
        description: What Sereno is and where to begin.
        section: Getting started
        order: 0
        ---

        # Start here

        Read [Delay](actions/delay.md#until), then [HTTP Request](actions/http-request.md) and the
        [notes](internal-notes.md). External: <https://example.com>.
        """,
        "actions/delay.md": """
        ---
        title: Delay
        description: Waits before the next step.
        section: Actions
        aliases: [old-delay]
        ---

        # Delay

        Pauses a run.

        ## Until

        Waits until a time.

        ### Until details

        Clock times are local.

        ```markdown
        ## Not a heading
        ```

        ## Errors

        <!-- maintainer note: keep this short -->
        A delay never fails. See [Start](../start-here.md).
        """,
        "actions/http-request.md": """
        ---
        title: HTTP Request
        section: Actions
        ---

        # HTTP Request

        Sends a request to an address and returns the response as the event.

        ## Error codes

        A timeout is http_timeout.
        """,
        "internal-notes.md": """
        ---
        title: Internal notes
        hidden: true
        ---

        # Internal notes

        Linkable, never listed. Zebra.
        """,
        "_draft.md": "# Draft\n\nNever a page.\n",
    ]

    init(pages: [String: String] = DocsFixture.pages) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sereno-docs-\(UUID().uuidString)", isDirectory: true)
        for (path, text) in pages {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(text.utf8).write(to: url)
        }
    }

    var docs: MCPDocs {
        MCPDocs(location: MCPDocsLocation(root: root), appVersion: "9.9.9")
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// The repository's own `docs/guides` and the skill's examples.
    static var repository: MCPDocsLocation {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return MCPDocsLocation(
            root: repo.appendingPathComponent("docs/guides", isDirectory: true),
            examplesRoot: repo.appendingPathComponent(".claude/skills/sereno-flows/references/examples")
        )
    }
}

extension MCPDocs {
    func call(_ tool: String, _ arguments: JSONValue = [:]) async -> MCPToolResult {
        let made = tool == "list_docs" ? MCPTools.listDocs(self) : MCPTools.readDoc(self)
        return await made.call(arguments)
    }
}

@Suite("MCP list_docs / read_doc (ADR 0043 §8)")
struct MCPDocsToolsTests {
    // MARK: schemas

    @Test("schemas: list_docs takes optional section and query (max 200); read_doc requires id, takes anchor")
    func schemas() async {
        let docs = MCPDocs(location: MCPDocsLocation(root: nil))
        let list = MCPTools.listDocs(docs)
        let read = MCPTools.readDoc(docs)
        #expect(list.name == "list_docs")
        #expect(read.name == "read_doc")
        #expect(Set(list.inputSchema["properties"]?.objectValue?.keys.map(\.self) ?? []) == ["section", "query"])
        #expect(list.inputSchema["required"] == nil)
        #expect(list.inputSchema["properties"]?["query"]?["maxLength"] == 200)
        #expect(Set(read.inputSchema["properties"]?.objectValue?.keys.map(\.self) ?? []) == ["id", "anchor"])
        #expect(read.inputSchema["required"] == ["id"])
        for tool in [list, read] {
            #expect(tool.inputSchema["additionalProperties"] == false)
            #expect(!tool.title.isEmpty)
            #expect(!tool.description.isEmpty)
        }
        let unknown = await docs.call("read_doc", ["id": "x", "path": "y"])
        #expect(unknown.isError)
        #expect(unknown.text.contains("Unknown argument \"path\""))
        let missing = await docs.call("read_doc", [:])
        #expect(missing.isError)
        #expect(missing.text == "id is required.")
    }

    // MARK: list_docs

    @Test("list_docs over a fixture root: visible pages in page-list order, hidden and partials left out")
    func listFixture() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let answer = await fixture.docs.call("list_docs")
        #expect(!answer.isError)
        #expect(answer.structured?["app_version"] == "9.9.9")
        let pages = try #require(answer.structured?["docs"]?.arrayValue)
        #expect(pages.compactMap { $0["id"]?.stringValue } == ["start-here", "actions/delay", "actions/http-request"])
        #expect(pages[0] == [
            "id": "start-here", "title": "Start here", "section": "Getting started",
            "description": "What Sereno is and where to begin.", "anchor": .null, "snippet": .null,
        ])
        // A page without a description gets the first paragraph.
        #expect(pages[2]["description"]?.stringValue?.hasPrefix("Sends a request") == true)

        let actions = await fixture.docs.call("list_docs", ["section": "actions"])
        #expect(actions.structured?["docs"]?.arrayValue?.compactMap { $0["section"]?.stringValue } == [
            "Actions", "Actions",
        ])
        let badSection = await fixture.docs.call("list_docs", ["section": "Recipes"])
        #expect(badSection.isError)
        #expect(badSection.text.contains("Getting started, Actions"))
    }

    @Test("list_docs with query: search results with anchor and snippet; hidden pages never found; 200-char cap")
    func listSearch() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let answer = await fixture.docs.call("list_docs", ["query": "clock tim"])
        let results = try #require(answer.structured?["docs"]?.arrayValue)
        #expect(results.count == 1)
        #expect(results.first?["id"] == "actions/delay")
        #expect(results.first?["anchor"] == "until-details")
        #expect(results.first?["snippet"]?.stringValue?.contains("Clock times") == true)

        let title = await fixture.docs.call("list_docs", ["query": "http"])
        #expect(title.structured?["docs"]?[0]?["id"] == "actions/http-request")

        let hidden = await fixture.docs.call("list_docs", ["query": "zebra"])
        #expect(hidden.structured?["docs"]?.arrayValue?.isEmpty == true)

        let filtered = await fixture.docs.call("list_docs", ["query": "delay", "section": "Getting started"])
        #expect(filtered.structured?["docs"]?.arrayValue?.compactMap { $0["id"]?.stringValue } == ["start-here"])

        let blank = await fixture.docs.call("list_docs", ["query": "   "])
        #expect(blank.structured?["docs"]?.arrayValue?.count == 3)

        let long = await fixture.docs.call("list_docs", ["query": .string(String(repeating: "a", count: 201))])
        #expect(long.isError)
        #expect(long.text.contains("200"))
    }

    // MARK: read_doc

    @Test("read_doc by id: Markdown without front matter or comments, anchors, linked page ids, app_version")
    func readByID() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let answer = await fixture.docs.call("read_doc", ["id": "actions/delay"])
        #expect(!answer.isError)
        let result = try #require(answer.structured)
        #expect(result["id"] == "actions/delay")
        #expect(result["title"] == "Delay")
        #expect(result["section"] == "Actions")
        #expect(result["anchor"] == .null)
        #expect(result["truncated"] == false)
        #expect(result["app_version"] == "9.9.9")
        let markdown = try #require(result["markdown"]?.stringValue)
        #expect(markdown.hasPrefix("# Delay\n"))
        #expect(!markdown.contains("---\ntitle"))
        #expect(!markdown.contains("maintainer note"))
        #expect(result["anchors"]?.arrayValue?.compactMap { $0["anchor"]?.stringValue } == [
            "delay", "until", "until-details", "errors",
        ])
        #expect(result["anchors"]?[2] == ["anchor": "until-details", "title": "Until details", "level": 3])
        #expect(result["links"] == ["start-here"])

        let start = await fixture.docs.call("read_doc", ["id": "start-here"])
        // Page links only, aliases followed, each once; external links are not listed.
        #expect(start.structured?["links"] == ["actions/delay", "actions/http-request", "internal-notes"])
    }

    @Test("read_doc resolves an alias and the forms an assistant writes (.md, docs/guides/, #anchor)")
    func readAliasAndForms() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let alias = await fixture.docs.call("read_doc", ["id": "old-delay"])
        #expect(alias.structured?["id"] == "actions/delay")
        let file = await fixture.docs.call("read_doc", ["id": "docs/guides/actions/http-request.md"])
        #expect(file.structured?["id"] == "actions/http-request")
        let hashed = await fixture.docs.call("read_doc", ["id": "actions/delay#errors"])
        #expect(hashed.structured?["anchor"] == "errors")
        #expect(hashed.structured?["markdown"]?.stringValue?.hasPrefix("## Errors\n") == true)
    }

    @Test("read_doc with anchor: that heading and what follows until a heading of the same or higher level")
    func readAnchorCut() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let until = await fixture.docs.call("read_doc", ["id": "actions/delay", "anchor": "until"])
        let markdown = try #require(until.structured?["markdown"]?.stringValue)
        #expect(markdown.hasPrefix("## Until\n"))
        #expect(markdown.contains("### Until details"))
        // A `##` inside fenced code is not a heading, so the cut runs past it.
        #expect(markdown.contains("## Not a heading"))
        #expect(!markdown.contains("## Errors"))
        #expect(markdown.hasSuffix("```\n"))

        let details = await fixture.docs.call("read_doc", ["id": "actions/delay", "anchor": "#until-details"])
        #expect(details.structured?["markdown"]?.stringValue?.hasPrefix("### Until details\n") == true)
        #expect(details.structured?["markdown"]?.stringValue?.contains("## Errors") == false)
        // The anchors list stays the whole page's.
        #expect(details.structured?["anchors"]?.arrayValue?.count == 4)
    }

    @Test("read_doc: an unknown id or anchor is isError naming up to five close ones")
    func readUnknown() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let typo = await fixture.docs.call("read_doc", ["id": "actions/dellay"])
        #expect(typo.isError)
        #expect(typo.text.contains("No Docs page \"actions/dellay\""))
        #expect(typo.structured?["suggestions"]?[0] == "actions/delay")

        let bare = await fixture.docs.call("read_doc", ["id": "http-request"])
        #expect(bare.structured?["suggestions"]?[0] == "actions/http-request")

        let words = await fixture.docs.call("read_doc", ["id": "request"])
        #expect(words.structured?["suggestions"]?.arrayValue?.contains("actions/http-request") == true)

        let nothing = await fixture.docs.call("read_doc", ["id": "qqqqqqqqqqqq"])
        #expect(nothing.isError)
        #expect(nothing.structured?["suggestions"] == [])
        #expect(nothing.text.contains("list_docs"))

        let anchor = await fixture.docs.call("read_doc", ["id": "actions/delay", "anchor": "unti"])
        #expect(anchor.isError)
        #expect(anchor.text.contains("No heading \"unti\" on actions/delay"))
        #expect(anchor.structured?["suggestions"]?[0] == "until")
        #expect((anchor.structured?["suggestions"]?.arrayValue?.count ?? 0) <= 5)
    }

    @Test("hidden pages: never listed or suggested, but read_doc opens them by id (linkable, ADR 0043 §3)")
    func hiddenPages() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let read = await fixture.docs.call("read_doc", ["id": "internal-notes"])
        #expect(!read.isError)
        #expect(read.structured?["title"] == "Internal notes")
        let typo = await fixture.docs.call("read_doc", ["id": "internal-note"])
        #expect(typo.structured?["suggestions"]?.arrayValue?.contains("internal-notes") == false)
        let partial = await fixture.docs.call("read_doc", ["id": "_draft"])
        #expect(partial.isError)
    }

    @Test("read_doc cuts Markdown over 256 KB at a line break and sets truncated")
    func oversize() async throws {
        let line = String(repeating: "lorem ipsum dolor ", count: 6) + "\n"
        let body = String(repeating: line, count: 300 * 1024 / line.utf8.count)
        let fixture = try DocsFixture(pages: ["big.md": "# Big\n\n" + body])
        defer { fixture.remove() }
        let answer = await fixture.docs.call("read_doc", ["id": "big"])
        #expect(answer.structured?["truncated"] == true)
        let markdown = try #require(answer.structured?["markdown"]?.stringValue)
        #expect(markdown.utf8.count <= MCPTools.docsMarkdownLimit)
        #expect(markdown.utf8.count > MCPTools.docsMarkdownLimit - line.utf8.count)
        #expect(markdown.hasSuffix("\n"))

        let (short, cut) = MCPTools.truncatedMarkdown("é\né\n", limit: 4)
        #expect(short == "é\n")
        #expect(cut)
        let (one, cutOne) = MCPTools.truncatedMarkdown("ééé", limit: 5)
        #expect(one == "éé")
        #expect(cutOne)
        #expect(MCPTools.truncatedMarkdown("abc", limit: 3) == ("abc", false))
    }

    // MARK: loading

    @Test("the library is read once, on first use; a missing folder is isError and also read once")
    func lazyOnce() async throws {
        let fixture = try DocsFixture()
        defer { fixture.remove() }
        let docs = fixture.docs
        #expect(await docs.loadCount == 0)
        _ = await docs.call("list_docs")
        _ = await docs.call("read_doc", ["id": "start-here"])
        _ = await docs.call("list_docs", ["query": "delay"])
        #expect(await docs.loadCount == 1)

        let missing = MCPDocs(location: MCPDocsLocation(root: fixture.root.appendingPathComponent("nope")))
        let first = await missing.call("list_docs")
        let second = await missing.call("read_doc", ["id": "start-here"])
        #expect(first.isError)
        #expect(second.isError)
        #expect(first.text == MCPDocs.unavailable.message)
        #expect(await missing.loadCount == 1)
    }

    @Test("the runtime's tools default to the bundle's guides/ (none under swift test: isError, not a crash)")
    func runtimeDefault() async throws {
        let harness = try MCPRuntimeHarness()
        #expect(harness.runtime.docs.location == .bundled())
        let answer = try await harness.call("list_docs")
        #expect(answer.isError)
        #expect(answer.text == MCPDocs.unavailable.message)
    }

    // MARK: the real docs/guides

    @Test("list_docs over the repository's docs/guides: every visible page, Start here first, the action pages")
    func listRepository() async throws {
        let docs = MCPDocs(location: DocsFixture.repository)
        let library = try DocsLibrary(root: #require(DocsFixture.repository.root))
        let answer = await docs.call("list_docs")
        #expect(!answer.isError)
        let ids = answer.structured?["docs"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? []
        #expect(ids == library.sections.flatMap(\.pages).map(\.id))
        #expect(ids.first == "start-here")
        for type in ["http-request", "delay", "run-command", "approval"] {
            #expect(ids.contains("actions/\(type)"))
        }
        let search = await docs.call("list_docs", ["query": "http request"])
        #expect(search.structured?["docs"]?[0]?["id"] == "actions/http-request")
        #expect((search.structured?["docs"]?.arrayValue?.count ?? 0) <= 20)
    }

    @Test("read_doc over the repository: every page reads, and every anchor of every page cuts at its heading")
    func readRepository() async throws {
        let location = DocsFixture.repository
        let library = try DocsLibrary(root: #require(location.root))
        let docs = MCPDocs(location: location)
        for page in library.pages {
            let whole = await docs.call("read_doc", ["id": .string(page.id)])
            #expect(!whole.isError, "\(page.id)")
            #expect(whole.structured?["markdown"]?.stringValue?.hasPrefix("---") == false, "\(page.id)")
            for heading in page.anchors {
                let cut = DocsSectionCut.section(of: page.markdown, anchors: page.anchors, heading: heading)
                let text = try #require(cut, "\(page.id)#\(heading.anchor)")
                let first = text.prefix { $0 != "\n" }
                #expect(
                    first.hasPrefix(String(repeating: "#", count: heading.level) + " "),
                    "\(page.id)#\(heading.anchor)"
                )
                #expect(
                    DocAnchor.slug(DocsSectionCut.plainText(String(first.drop { $0 == "#" || $0 == " " })))
                        .hasPrefix(DocAnchor.slug(heading.title)),
                    "\(page.id)#\(heading.anchor)"
                )
            }
        }
        let anchored = await docs.call("read_doc", ["id": "run-command", "anchor": "error-codes-in-run-history"])
        if library.page(id: "run-command")?.anchors
            .contains(where: { $0.anchor == "error-codes-in-run-history" }) == true
        {
            #expect(anchored.structured?["markdown"]?.stringValue?.hasPrefix("#") == true)
        }
    }
}
