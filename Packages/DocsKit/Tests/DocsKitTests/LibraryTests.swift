@testable import DocsKit
import Foundation
import Testing

@Suite("Library: discovery, sections, links (ADR 0043 §1–§3, §6)")
struct LibraryTests {
    static func fixture() throws -> DocsLibrary {
        try DocsLibrary(root: Paths.fixtureDocs)
    }

    @Test func discoversPagesAndSkipsPartialsAndImages() throws {
        let library = try Self.fixture()
        #expect(Set(library.pages.map(\.id)) == [
            "index", "getting-started/your-first-flow", "actions/delay", "actions/notify", "zebra/odd",
        ])
        #expect(library.loadIssues.isEmpty, "\(library.loadIssues)")
    }

    @Test func sectionsInTheFixedOrderThenUnknownByName() throws {
        let library = try Self.fixture()
        #expect(library.sections.map(\.name) == ["Getting started", "Actions", "Zebra"])
        #expect(library.sections[0].pages.map(\.id) == ["index", "getting-started/your-first-flow"])
        #expect(library.sections[1].pages.map(\.id) == ["actions/delay"], "hidden pages are not in the sidebar")
        #expect(library.pages.map(\.id).contains("actions/notify"), "but they are still pages")
    }

    @Test func orderThenTitle() {
        let library = DocsLibrary(files: [
            "a/zeta.md": "# Zeta",
            "a/alpha.md": "# Alpha",
            "a/second.md": "---\norder: 2\n---\n# Second",
            "a/first.md": "---\norder: 1\n---\n# Z first",
            "root.md": "# Root",
            "other.md": "---\nsection: Reference\n---\n# Ref",
            "x.md": "---\nsection: Aardvark\n---\n# Unknown section",
        ])
        #expect(library.sections.map(\.name) == ["Guides", "Reference", "A", "Aardvark"])
        #expect(library.sections.first { $0.name == "A" }?.pages.map(\.title) == ["Z first", "Second", "Alpha", "Zeta"])
    }

    @Test func aliasesResolve() throws {
        let library = try Self.fixture()
        #expect(library.page(id: "start")?.id == "index")
        #expect(library.page(id: "welcome")?.id == "index")
        #expect(library.page(id: "nope") == nil)
        let first = try #require(library.page(id: "getting-started/your-first-flow"))
        #expect(library.resolve(.page(id: "start", anchor: nil), from: first) == DocRoute(pageID: "index"))
        #expect(library.resolve(.page(id: "actions/delay", anchor: "until-1"), from: first)
            == DocRoute(pageID: "actions/delay", anchor: "until-1"))
        #expect(library.resolve(.page(id: "actions/delay", anchor: "nope"), from: first) == nil)
        #expect(library.resolve(.anchor("make-it-run"), from: first) == DocRoute(
            pageID: first.id,
            anchor: "make-it-run"
        ))
        #expect(try library.resolve(.external(#require(URL(string: "https://apple.com"))), from: first) == nil)
    }

    @Test func duplicateAliasesAndIdsAreIssues() {
        let library = DocsLibrary(files: [
            "a.md": "---\naliases: [b, old]\n---\n# A",
            "b.md": "# B",
            "c.md": "---\naliases: [old]\n---\n# C",
        ])
        #expect(library.loadIssues.map(\.code) == [.duplicateAlias, .duplicateAlias])
    }

    @Test func fixtureValidatesCleanAgainstTheRepository() throws {
        let library = try Self.fixture()
        let issues = library.validate(repositoryRoot: Paths.repositoryRoot)
        // The fixture's `../start.md` reaches `index.md` through its alias, as an old link to a moved page does.
        #expect(issues.isEmpty, "\(issues)")
    }

    @Test func validationFindsEveryKindOfDrift() {
        let library = DocsLibrary(files: [
            "a.md": """
            ---
            colour: blue
            ---
            Text with [missing](nope.md), [bad anchor](b.md#nowhere), [here](#gone), [insecure](http://x.com),
            [source](../PRD.md) and [example](../../.claude/skills/sereno-flows/references/examples/none.flow.json).

            ![](images/x.png) ![remote](https://example.com/a.png)

            ```json sereno-example
            { not json
            ```

            A token: xoxb-123456789.
            """,
            "b.md": "# B",
        ])
        let codes = library.validate(repositoryRoot: Paths.repositoryRoot).map(\.code)
        #expect(codes.contains(.frontMatter))
        #expect(codes.contains(.missingTitle))
        #expect(codes.count { $0 == .brokenLink } == 2, "nope.md and the missing example; ../PRD.md exists")
        #expect(codes.count { $0 == .missingAnchor } == 2)
        #expect(codes.contains(.rejectedLink))
        #expect(codes.contains(.imageWithoutAlt))
        #expect(codes.contains(.rejectedImage))
        #expect(codes.contains(.invalidExample))
        #expect(codes.contains(.credentialShaped))
    }

    @Test func credentialShapes() {
        let shapes = [
            "xox" + "b-1234567890",
            "gh" + "p_" + String(repeating: "a", count: 36),
            "s" + "k-" + String(repeating: "A", count: 30),
            "ey" + "JhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.SflKxwRJSMeKKF2QT4",
            "client secret: " + String(repeating: "ab12", count: 10),
        ]
        for shape in shapes {
            #expect(!DocsLibrary.credentialShapedStrings(in: "before \(shape) after").isEmpty, "\(shape)")
        }
        #expect(DocsLibrary.credentialShapedStrings(in: "Header `Authorization` = `Bearer {{ credentials.slack }}`, "
                + "task-runner, sk-short, the secret is in the Keychain").isEmpty)
    }

    @Test func imagesLoadOnlyAsRegularFilesInsideTheRoot() throws {
        let library = try Self.fixture()
        let page = try #require(library.page(id: "getting-started/your-first-flow"))
        let image = try #require(page.images.first)
        #expect(image.alt == "The canvas with two actions")
        #expect(library.imageURL(for: image.source)?.lastPathComponent == "canvas.png")
        #expect(library.imageURL(for: .bundled(path: "images/none.png")) == nil)
        #expect(library.imageURL(for: .bundled(path: "../Package.swift")) == nil)
        #expect(library.imageURL(for: .rejected(destination: "x", reason: .remote)) == nil)
    }

    @Test func symlinksAreRefused() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("docskit-\(UUID().uuidString)")
        try fileManager.createDirectory(at: root.appendingPathComponent("images"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }
        try Data("# Real".utf8).write(to: root.appendingPathComponent("real.md"))
        try Data([0x89]).write(to: root.appendingPathComponent("images/real.png"))
        try fileManager.createSymbolicLink(
            at: root.appendingPathComponent("link.md"), withDestinationURL: root.appendingPathComponent("real.md")
        )
        try fileManager.createSymbolicLink(
            at: root.appendingPathComponent("images/link.png"),
            withDestinationURL: root.appendingPathComponent("images/real.png")
        )
        let library = try DocsLibrary(root: root)
        #expect(library.pages.map(\.id) == ["real"])
        #expect(library.loadIssues.map(\.code) == [.symlink])
        #expect(library.imageURL(for: .bundled(path: "images/link.png")) == nil)
        #expect(library.imageURL(for: .bundled(path: "images/real.png")) != nil)
    }

    @Test func missingRootThrows() {
        #expect(throws: (any Error).self) {
            try DocsLibrary(root: URL(fileURLWithPath: "/nonexistent-docskit-root"))
        }
    }

    @Test func markdownForAssistantsHasNoFrontMatterOrComments() throws {
        let library = try Self.fixture()
        let page = try #require(library.page(id: "getting-started/your-first-flow"))
        #expect(!page.markdown.contains("<!--"))
        #expect(page.markdown.hasPrefix("# Your first Flow"))
        let index = try #require(library.page(id: "index"))
        #expect(index.markdown.hasPrefix("# Welcome to Sereno"))
        #expect(index.title == "Start here")
        #expect(index.description == "What Sereno is, in one page.")
    }
}
