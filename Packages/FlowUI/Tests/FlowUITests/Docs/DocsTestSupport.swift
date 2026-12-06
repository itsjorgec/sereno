// DocsTestSupport — the repository's own `docs/guides` and skill examples, read through `#filePath`, so the Docs
// tests run against the pages the app bundles (ADR 0043 §2, §10).

import DocsKit
@testable import FlowUI
import Foundation
import Testing

enum DocsTestSupport {
    /// The repository root (`Packages/FlowUI/Tests/FlowUITests/Docs/<file>` is five levels below it).
    static let repositoryRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 6 {
            url.deleteLastPathComponent()
        }
        return url
    }()

    static let source = DocsSource(
        root: repositoryRoot.appending(path: "docs/guides"),
        examplesRoot: repositoryRoot.appending(path: ".claude/skills/sereno-flows/references/examples"),
        appVersion: "1.0 (7)"
    )

    /// The real library, read once per call.
    static func library() throws -> DocsLibrary {
        try DocsLibrary(root: #require(source.root), examplesRoot: source.examplesRoot)
    }
}
