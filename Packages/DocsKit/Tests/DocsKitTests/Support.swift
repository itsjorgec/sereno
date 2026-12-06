import DocsKit
import Foundation

/// Paths the tests read: the repository's own `docs/guides` and the fixture tree next to this file.
enum Paths {
    /// This file sits four levels below the repository root (Packages/DocsKit/Tests/DocsKitTests).
    static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static let guides = repositoryRoot.appendingPathComponent("docs/guides")
    static let examples = repositoryRoot.appendingPathComponent(".claude/skills/sereno-flows/references/examples")
    static let fixtureDocs = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/docs")
}

/// Parses one Markdown body as the page `id`.
func blocks(_ markdown: String, page id: String = "page") -> [DocBlock] {
    DocMarkdown.parse(markdown, pageID: id).blocks
}
