// Fixtures — loads the committed `.flow.json` fixtures for the FlowFormat test suite.
//
// Every fixture is loaded two ways: `data(_:)` reads the copy this test target bundles via
// `Package.swift`'s `resources: [.copy("Fixtures")]`, and `repoData(_:)` reads the same-named file
// straight out of the repo's committed `Fixtures/` directory (which this package may not edit) via
// `#filePath`. `FlowDocumentDecodingTests.bundledFixturesMatchRepoFixtures` compares the two so a
// stale bundled copy — edited here but never re-synced from `Fixtures/` — fails loudly instead of
// silently testing against the wrong bytes.
import Foundation

enum FixtureError: Error {
    case missing(String)
}

enum Fixtures {
    /// The named fixture (e.g. `"sample-flow.flow.json"`) as bundled under
    /// `Tests/FlowFormatTests/Fixtures/`.
    static func data(_ filename: String) throws -> Data {
        let base = filename.replacingOccurrences(of: ".json", with: "")
        guard let url = Bundle.module.url(forResource: base, withExtension: "json", subdirectory: "Fixtures") else {
            throw FixtureError.missing(filename)
        }
        return try Data(contentsOf: url)
    }

    /// The same named fixture, read directly from the repo's committed `Fixtures/` directory.
    static func repoData(_ filename: String) throws -> Data {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Packages/FlowFormat/Tests/FlowFormatTests/Support/Fixtures.swift, six levels above
        // the repo root: Support/, FlowFormatTests/, Tests/, FlowFormat/, Packages/, then root.
        let repoRoot = thisFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repoRoot.appendingPathComponent("Fixtures").appendingPathComponent(filename)
        return try Data(contentsOf: url)
    }
}
