// GuidesDriftTests — the repository's own `docs/guides`, read the way the app reads its bundled copy (ADR 0043 §10).
// A page that breaks a rule here fails CI, so the Help a build ships has no dead link, missing anchor, untitled
// page, unknown front matter key, remote or alt-less image, symlink, credential-shaped string or broken example.
// The authoring rules are in Packages/DocsKit/CLAUDE.md.
@testable import DocsKit
import FlowFormat
import Foundation
import Testing

@Suite("Drift: docs/guides (ADR 0043 §10)")
struct GuidesDriftTests {
    static let library: DocsLibrary? = try? DocsLibrary(root: Paths.guides, examplesRoot: Paths.examples)

    static var pageIDs: [String] {
        library?.pages.map(\.id) ?? []
    }

    @Test func theGuidesTreeLoads() throws {
        let library = try #require(Self.library, "docs/guides not found at \(Paths.guides.path)")
        #expect(!library.pages.isEmpty)
        #expect(library.loadIssues.isEmpty, "\(library.loadIssues.map(\.description).joined(separator: "\n"))")
    }

    @Test func noDriftIssues() throws {
        let library = try #require(Self.library)
        let issues = library.validate(repositoryRoot: Paths.repositoryRoot)
        #expect(issues.isEmpty, "\n\(issues.map(\.description).joined(separator: "\n"))")
    }

    @Test("every page has a title", arguments: pageIDs)
    func pageHasATitle(id: String) throws {
        let page = try #require(Self.library?.page(id: id))
        #expect(page.hasExplicitTitle, "\(page.path): add `title:` front matter or a `#` heading")
        #expect(!page.blocks.isEmpty, "\(page.path) renders nothing")
    }

    @Test("every sereno-example block and linked example validates through FlowFormat", arguments: pageIDs)
    func examplesValidate(id: String) throws {
        let library = try #require(Self.library)
        let page = try #require(library.page(id: id))
        var documents: [(String, Data)] = page.examples.enumerated().map { (
            "block \($0.offset + 1)",
            Data($0.element.utf8)
        ) }
        for link in page.links {
            guard case let .example(name) = link.target else { continue }
            let url = try #require(library.exampleURL(name: name), "\(page.path): no bundled example \(name)")
            try documents.append((name, Data(contentsOf: url)))
        }
        for (label, data) in documents {
            let report = DocumentReport(validating: data)
            #expect(report.errors.isEmpty, "\(page.path) \(label):\n\(report.text)")
            let text = try #require(String(bytes: data, encoding: .utf8), "\(page.path) \(label): not UTF-8")
            #expect(!text.contains("homekit:"), "\(page.path) \(label): use $device.<ref>, never a raw device id")
            // No credential value. Not `SecretRedactor`: it masks every value under a key like `secret`, and a
            // Webhook's `secret` holds a credential *name*, so it would flag the skill's own clean example.
            #expect(
                DocsLibrary.credentialShapedStrings(in: text).isEmpty,
                "\(page.path) \(label): holds a credential-shaped value"
            )
        }
    }

    @Test func noSymlinksAnywhereInTheTree() {
        let enumerator = FileManager.default.enumerator(
            at: Paths.guides, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []
        )
        var links: [String] = []
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                links.append(url.path)
            }
        }
        #expect(links.isEmpty, "\(links)")
    }

    /// The ADR's parser spike, kept as a test: Foundation's parser reads every page of the tree and the template
    /// reference (wherever it lives now) into blocks, with the block kinds the pages use, and drops raw HTML.
    @Test func parserSpikeOverTheRealPages() throws {
        let library = try #require(Self.library)
        var sources = library.pages.map { ($0.path, $0.blocks) }
        let template = Paths.repositoryRoot.appendingPathComponent("docs/TEMPLATE.md")
        if let text = try? String(contentsOf: template, encoding: .utf8) {
            sources.append(("TEMPLATE.md", DocPage(path: "templates.md", source: text).blocks))
        }
        var kinds: Set<String> = []
        for (path, blocks) in sources {
            #expect(!blocks.isEmpty, "\(path)")
            for block in blocks.flatMap(\.flattened) {
                kinds.insert(Self.kind(block))
                #expect(!block.plainText.contains("<!--"), "\(path): an HTML comment leaked into the text")
            }
        }
        for needed in ["heading", "paragraph", "list", "code", "table"] {
            #expect(kinds.contains(needed), "no page produced a \(needed) block: \(kinds.sorted())")
        }
    }

    static func kind(_ block: DocBlock) -> String {
        switch block {
        case .heading: "heading"
        case .paragraph: "paragraph"
        case .list: "list"
        case .quote: "quote"
        case .callout: "callout"
        case .code: "code"
        case .example: "example"
        case .table: "table"
        case .image: "image"
        case .rule: "rule"
        }
    }
}
