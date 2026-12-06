// DocsModelTests — the Docs section's state (ADR 0043 §5, D-172, D-173, D-177): the remembered page, Start here,
// the not-found page, link routing, search with ↑ ↓ ↩ ⎋, the palette's Docs group, pages as Back / Forward entries
// (D-101), the Help menu and ⌘F in Docs, and Open in Sereno going through the import path (D-178).

import DocsKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@MainActor
struct DocsModelTests {
    private static let pages = [
        "start-here.md": "---\ntitle: Start here\norder: 0\nsection: Getting started\n---\n\n"
            + "# Start here\n\nWelcome.\n",
        "actions/delay.md": "---\ntitle: Delay\nsection: Actions\n---\n\n# Delay\n\nWaits.\n\n## Until\n\nA moment.\n",
        "templates.md": "---\ntitle: Templates\nsection: Templates\n---\n\nSee [Delay](actions/delay.md#until).\n",
    ]

    private func model(defaults: UserDefaults? = nil) throws -> DocsModel {
        try DocsModel(library: DocsLibrary(files: Self.pages), defaults: defaults ?? UITest.defaults())
    }

    @Test("Start here first, then the page shown last (ui.docs.lastPage)")
    func remembersTheLastPage() throws {
        let defaults = try UITest.defaults()
        let docs = try model(defaults: defaults)
        #expect(docs.pageID == DocTopic.startPageID)
        #expect(docs.page?.title == "Start here")
        docs.show(DocRoute(pageID: "actions/delay", anchor: "until"))
        #expect(docs.highlight?.anchor == "until")
        #expect(defaults.string(forKey: DocsModel.lastPageKey) == "actions/delay")
        let again = try model(defaults: defaults)
        #expect(again.page?.title == "Delay")
        #expect(again.highlight == nil)
    }

    @Test("an unknown page is the not-found page; Start here is a click away")
    func notFound() throws {
        let docs = try model()
        docs.show(DocRoute(pageID: "actions/teleport"))
        #expect(docs.isNotFound)
        #expect(docs.page == nil)
        #expect(DocPageView.notFoundTitle == "This page isn't in this version of Sereno.")
    }

    @Test("links route to pages and headings; anything that leaves Docs does not")
    func linkRoutes() throws {
        let docs = try model()
        docs.show(DocRoute(pageID: "templates"))
        #expect(docs.route(for: .page(id: "actions/delay", anchor: "until"))
            == DocRoute(pageID: "actions/delay", anchor: "until"))
        // A heading missing in this version opens the page's top (D-174).
        #expect(docs.route(for: .page(id: "actions/delay", anchor: "gone")) == DocRoute(pageID: "actions/delay"))
        #expect(docs.route(for: .page(id: "nowhere", anchor: nil)) == DocRoute(pageID: "nowhere"))
        #expect(try docs.route(for: .external(#require(URL(string: "https://example.com")))) == nil)
        #expect(docs.route(for: .source(path: "docs/DESIGN.md", anchor: nil)) == nil)
    }

    @Test("search: results as you type, ↑ ↓ clamp, ↩ opens at the heading, ⎋ clears")
    func search() throws {
        let docs = try model()
        docs.searchText = "unt"
        #expect(docs.isSearching)
        let first = try #require(docs.results.first)
        #expect(first.pageID == "actions/delay")
        docs.moveSelection(-1)
        #expect(docs.selectedResult == 0)
        docs.moveSelection(5)
        #expect(docs.selectedResult == docs.results.count - 1)
        docs.selectedResult = 0
        #expect(docs.openResult() == DocRoute(pageID: "actions/delay", anchor: first.anchor))
        docs.clearSearch()
        #expect(!docs.isSearching)
        #expect(docs.results.isEmpty)
        #expect(docs.openResult() == nil)
    }

    @Test("the footer names the version")
    func footer() {
        #expect(DocPageView.footer(version: "1.0 (7)") == "Sereno 1.0 (7) · These pages match this version.")
        #expect(DocPageView.footer(version: "") == "Sereno · These pages match this version.")
    }

    @Test("the page's own H1 is the title, never drawn twice")
    func titleOnce() throws {
        let page = try #require(try model().library?.page(id: "actions/delay"))
        let headings = DocPageView.bodyBlocks(page).compactMap { block -> Int? in
            if case let .heading(level, _, _) = block {
                return level
            }
            return nil
        }
        #expect(headings == [2])
    }

    @Test("the bundled tree loads off the main actor; no folder means no pages")
    func loading() async throws {
        let docs = try DocsModel(source: DocsTestSupport.source, defaults: UITest.defaults())
        docs.start()
        await docs.waitUntilLoaded()
        #expect(docs.phase == .loaded)
        #expect(docs.sections.first?.name == "Getting started")
        #expect(docs.sections.first?.pages.first?.id == DocTopic.startPageID)
        #expect(docs.page?.id == DocTopic.startPageID)
        #expect(docs.exampleText(name: "light-on-at-sunset.flow.json")?.contains("sereno.flow") == true)

        let none = try DocsModel(source: .none, defaults: UITest.defaults())
        none.start()
        #expect(none.phase == .unavailable)
        #expect(none.isNotFound)
    }

    @Test("⌘K: up to three Docs results in a Docs group, after the others, that open the page")
    func paletteGroup() throws {
        let docs = try model()
        let context = PaletteContext(docsIndex: docs.index)
        let sections = PaletteSearch.sections(mode: .commands, query: "delay", context: context)
        let group = try #require(sections.last)
        #expect(group.group == .docs)
        #expect(group.group.title == "Docs")
        #expect(group.items.count <= DesignTokens.Metrics.Docs.paletteResultLimit)
        #expect(group.items.first?.choice == .openDoc(pageID: "actions/delay", anchor: nil))
        #expect(PaletteSearch.sections(mode: .commands, query: "", context: context).allSatisfy { $0.group != .docs })
        #expect(PaletteSearch.commands("open docs").first?.title == "Open Docs")
    }
}

@MainActor
struct DocsNavigationTests {
    private func makeApp() throws -> AppModel {
        try AppModel(
            runtime: UITest.runtime(), docs: DocsTestSupport.source, defaults: UITest.defaults(),
            clipboard: MemoryClipboard(), autosaveDelay: nil, pollInterval: .milliseconds(5)
        )
    }

    private func settle(_ app: AppModel, at place: NavigationPlace) async throws {
        try await UITest.waitUntil("the history to record \(place)") { app.navigation.current == place }
    }

    @Test("Learn more is one entry; Back returns to where it came from, Forward to the page")
    func learnMoreAndBack() async throws {
        let app = try makeApp()
        app.selectedSection = .credentials
        try await settle(app, at: .credentials)
        app.showDocs(.action(.delay))
        #expect(app.selectedSection == .docs)
        try await settle(app, at: .docs("actions/delay"))
        #expect(app.docsModel.highlight == nil)
        app.showDocs(.page("run-command", anchor: "error-codes-in-run-history"))
        try await settle(app, at: .docs("run-command"))
        app.navigate(.back)
        #expect(app.docsModel.pageID == "actions/delay")
        app.navigate(.back)
        #expect(app.selectedSection == .credentials)
        app.navigate(.forward)
        #expect(app.selectedSection == .docs)
        #expect(app.docsModel.pageID == "actions/delay")
        await app.docsModel.waitUntilLoaded()
        #expect(app.title(of: .docs("actions/delay")) == "Delay")
    }

    @Test("the sidebar row and ⌘? open the page shown last")
    func openDocs() throws {
        let app = try makeApp()
        app.showDocs()
        #expect(app.selectedSection == .docs)
        #expect(app.docsModel.pageID == DocTopic.startPageID)
        let bindings = ShellMenuBindings.make(model: app)
        app.selectedSection = .flows
        bindings[.openDocs]?.perform()
        #expect(app.selectedSection == .docs)
        #expect(MenuCommand.openDocs.title == "Sereno Help")
        #expect(MenuCommand.openDocs.shortcut?.display == "⌘?")
        #expect(MenuCommand.keyboardShortcuts.shortcut == nil)
        #expect(KeyboardMap.entries.contains { $0.keys == "?" && $0.command == .keyboardShortcuts })
        #expect(KeyboardMap.entries.contains { $0.keys == "⌘?" && $0.command == .openDocs })
    }

    @Test("⌘F in Docs focuses Search Docs; without an open Flow elsewhere it is off")
    func findInDocs() throws {
        let app = try makeApp()
        let bindings = ShellMenuBindings.make(model: app)
        let find = try #require(bindings[.findInFlow])
        app.selectedSection = .devices
        #expect(!find.isEnabled())
        app.showDocs()
        #expect(find.isEnabled())
        let before = app.docsModel.searchFocusRequest
        find.perform()
        #expect(app.docsModel.searchFocusRequest == before + 1)
    }

    @Test("Open in Sereno hands the example to the import sheet, marked as from Docs")
    func openExample() async throws {
        let app = try makeApp()
        let docs = app.docsModel
        docs.start()
        await docs.waitUntilLoaded()
        let json = try #require(docs.exampleText(name: "light-on-at-sunset.flow.json"))
        #expect(DocExampleSummary.read(json)?.kind == .flow)
        #expect(app.openDocsExample(json))
        #expect(app.pendingPaste == Data(json.utf8))
        #expect(app.importFromDocs)
        #expect(app.isNavigationBlocked)
        app.clearPendingImport()
        #expect(!app.importFromDocs)
        #expect(!app.openDocsExample("{ \"format\": \"sereno.backup\" }"))
        #expect(app.pendingPaste == nil)
        #expect(ImportText.docsNote == "From Sereno Docs. It starts disabled.")
    }

    @Test("every json sereno-example block on the real pages reads as a card")
    func examplesRead() throws {
        let library = try DocsTestSupport.library()
        let examples = library.pages.flatMap(\.examples)
        #expect(!examples.isEmpty)
        for json in examples {
            #expect(DocExampleSummary.read(json) != nil, "an example does not open: \(json.prefix(80))")
        }
        #expect(DocExampleSummary.read("{ \"format\": \"sereno.flow\", \"format_version\": 99 }") == nil)
    }
}
