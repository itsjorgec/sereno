@testable import DocsKit
import Testing

@Suite("Search (ADR 0043 §5, D-173)")
struct SearchTests {
    static let library = DocsLibrary(files: [
        "lamp.md": "# Lamp timer\n\nTurns a light off later.",
        "delay.md": """
        ---
        description: Waits before the next step; a lamp example.
        ---
        # Delay

        Intro text.

        ## Lamp after sunset

        Body about something else.
        """,
        "body.md": "# Body only\n\nThe word lamp is only in the body here.\n\n## Other\n\nA café near the lamp.",
        "hidden.md": "---\nhidden: true\n---\n# Lamp secret",
    ])
    static let index = DocsIndex(library: library)

    @Test func titleThenHeadingThenDescriptionThenBody() {
        let results = Self.index.search("lamp")
        #expect(results.map(\.pageID) == ["lamp", "delay", "body"])
        #expect(results.map(\.field) == [.title, .heading, .body])
        #expect(results[1].anchor == "lamp-after-sunset")
        #expect(results[1].heading == "Lamp after sunset")
    }

    @Test func descriptionRanksAboveBody() {
        let library = DocsLibrary(files: [
            "a.md": "# A\n\nmentions widget in the body",
            "b.md": "---\ndescription: about the widget\n---\n# B\n\nnothing",
        ])
        #expect(DocsIndex(library: library).search("widget").map(\.pageID) == ["b", "a"])
    }

    @Test func everyTermMustMatchAndTheLastIsAPrefix() {
        #expect(Self.index.search("lamp sun").map(\.pageID) == ["delay"])
        #expect(Self.index.search("lam").count == 3)
        #expect(Self.index.search("lam timer").isEmpty, "only the last term is a prefix")
        #expect(Self.index.search("lamp zebra").isEmpty)
        #expect(Self.index.search("  ").isEmpty)
        #expect(Self.index.search("lamp", limit: 1).count == 1)
    }

    @Test func foldsCaseAndDiacritics() {
        #expect(Self.index.search("CAFE").map(\.pageID) == ["body"])
        #expect(Self.index.search("café").map(\.pageID) == ["body"])
        #expect(Self.index.search("cafe").first?.anchor == "other")
    }

    @Test func hiddenPagesAreLeftOut() {
        #expect(!Self.index.search("secret").contains { $0.pageID == "hidden" })
    }

    @Test func snippetIsOneLineAroundTheHit() {
        let long = String(repeating: "filler words here ", count: 30) + "the needle sits here " +
            String(repeating: "more filler ", count: 30)
        let snippet = DocsIndex.snippet(long, terms: ["needle"])
        #expect(snippet.contains("needle"))
        #expect(snippet.count <= 142)
        #expect(snippet.hasPrefix("…") && snippet.hasSuffix("…"))
        #expect(!snippet.contains("\n"))
    }
}
