@testable import DocsKit
import Testing

@Suite("Front matter (ADR 0043 §3)")
struct FrontMatterTests {
    @Test func readsEveryKeyAndStripsTheBlock() {
        let result = DocFrontMatterParser.parse("""
        ---
        title: "Delay: wait, then go on"
        description: It's a 'quoted' line
        section: Actions
        order: 3
        aliases: [delay, "old/delay", 'wait']
        hidden: true
        # a comment

        ---
        # Body
        """)
        #expect(result.issues.isEmpty)
        #expect(result.hasBlock)
        #expect(result.frontMatter == DocFrontMatter(
            title: "Delay: wait, then go on",
            description: "It's a 'quoted' line",
            section: "Actions",
            order: 3,
            aliases: ["delay", "old/delay", "wait"],
            hidden: true
        ))
        #expect(result.body == "# Body")
        #expect(result.bodyStartLine == 11)
    }

    @Test func noBlockLeavesTheSourceAlone() {
        let result = DocFrontMatterParser.parse("# Title\n\n---\n")
        #expect(!result.hasBlock)
        #expect(result.body == "# Title\n\n---\n")
        #expect(result.frontMatter == DocFrontMatter())
    }

    @Test func unterminatedBlockIsReportedAndReadAsBody() {
        let result = DocFrontMatterParser.parse("---\ntitle: x\n# Title")
        #expect(result.issues == [.unterminated])
        #expect(result.body.hasPrefix("---"))
        #expect(result.frontMatter.title == nil)
    }

    @Test func unknownKeyIsReportedButTheRestApplies() {
        let result = DocFrontMatterParser.parse("---\ntitle: A\ntitel: B\n---\n")
        #expect(result.issues == [.unknownKey("titel", line: 3)])
        #expect(result.frontMatter.title == "A")
    }

    @Test(arguments: [
        ("order: three", DocFrontMatterIssue.wrongType(key: "order", expected: "an integer", line: 2)),
        ("order: \"3\"", .wrongType(key: "order", expected: "an integer", line: 2)),
        ("hidden: yes", .wrongType(key: "hidden", expected: "true or false", line: 2)),
        ("aliases: a, b", .wrongType(key: "aliases", expected: "a list like [a, b]", line: 2)),
        ("title: [a]", .wrongType(key: "title", expected: "a string", line: 2)),
        ("just text", .malformedLine(line: 2, text: "just text")),
        ("title: \"open", .malformedLine(line: 2, text: "title: \"open")),
        ("aliases: [a, ]", .malformedLine(line: 2, text: "aliases: [a, ]")),
    ])
    func malformedValuesInvalidateTheBlock(line: String, issue: DocFrontMatterIssue) {
        let result = DocFrontMatterParser.parse("---\n\(line)\nsection: Kept?\n---\nbody")
        #expect(result.issues == [issue])
        #expect(result.frontMatter == DocFrontMatter(), "a malformed block applies nothing; fallbacks win")
        #expect(result.body == "body")
    }

    @Test func duplicateKeyIsReported() {
        let result = DocFrontMatterParser.parse("---\norder: 1\norder: 2\n---\n")
        #expect(result.issues == [.duplicateKey("order", line: 3)])
    }

    @Test func crlfAndByteOrderMarkAreAccepted() {
        let result = DocFrontMatterParser.parse("\u{FEFF}---\r\ntitle: Windows\r\n---\r\n# Hi")
        #expect(result.issues.isEmpty)
        #expect(result.frontMatter.title == "Windows")
        #expect(result.body == "# Hi")
    }

    @Test func pageFallbacks() {
        let fromHeading = DocPage(path: "getting-started/first-steps.md", source: "# First steps\n\n" + String(
            repeating: "word ", count: 60
        ))
        #expect(fromHeading.title == "First steps")
        #expect(fromHeading.hasExplicitTitle)
        #expect(fromHeading.section == "Getting started")
        #expect(fromHeading.description.count <= 160)
        #expect(fromHeading.description.hasSuffix("…"))

        let bare = DocPage(path: "how-it-works.md", source: "Just text.")
        #expect(bare.title == "How it works")
        #expect(!bare.hasExplicitTitle)
        #expect(bare.section == DocsLibrary.rootSection)
        #expect(bare.description == "Just text.")

        let explicit = DocPage(path: "a/b.md", source: "---\ntitle: T\nsection: S\ndescription: D\n---\n# H\n\nP")
        #expect((explicit.title, explicit.section, explicit.description) == ("T", "S", "D"))
    }
}
