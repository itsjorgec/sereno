// MCPDocs — the bundled Docs pages behind MCP's `list_docs` and `read_doc` (ADR 0043 §8). The library is read
// lazily, once per runtime, on the first call that needs it; a root that cannot be read is remembered too, so a
// build without the folder answers `isError` without touching the disk again.

import DocsKit
import FlowFormat
import Foundation

/// Where the Docs pages and the skill examples live. The app bundle carries them as `Contents/Resources/guides`
/// and `Contents/Resources/examples` (ADR 0043 §2); tests pass a folder of their own.
public struct MCPDocsLocation: Sendable, Hashable {
    /// The docs root (`guides/`); `nil` when there is none (the tools then answer `isError`).
    public var root: URL?
    /// The skill examples folder (`examples/`).
    public var examplesRoot: URL?

    public init(root: URL?, examplesRoot: URL? = nil) {
        self.root = root
        self.examplesRoot = examplesRoot
    }

    /// `guides/` and `examples/` inside `bundle`'s resources: the app's own copy, the default.
    public static func bundled(_ bundle: Bundle = .main) -> MCPDocsLocation {
        let resources = bundle.resourceURL
        return MCPDocsLocation(
            root: resources?.appendingPathComponent("guides", isDirectory: true),
            examplesRoot: resources?.appendingPathComponent("examples", isDirectory: true)
        )
    }
}

/// The Docs library and its search index, read once on first use.
actor MCPDocs {
    struct Loaded: Sendable {
        let library: DocsLibrary
        let index: DocsIndex
    }

    nonisolated let location: MCPDocsLocation
    /// The running app's version, returned as `app_version` (the pages are the ones in the build).
    nonisolated let appVersion: String
    private var loaded: Result<Loaded, MCPToolFailure>?
    /// How many times the folder was read (at most one); tests check the "once".
    private(set) var loadCount = 0

    init(location: MCPDocsLocation, appVersion: String = MCPDocs.currentAppVersion) {
        self.location = location
        self.appVersion = appVersion
    }

    /// `CFBundleShortVersionString` of the main bundle, else FlowFormat's version (as the server's own version).
    static var currentAppVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? FlowFormat.currentAppVersion
    }

    static let unavailable = MCPToolFailure("The Docs pages are not available in this build of Sereno.")

    /// The library and index, reading the root on the first call only.
    func load() throws(MCPToolFailure) -> Loaded {
        if let loaded {
            return try loaded.get()
        }
        loadCount += 1
        let result: Result<Loaded, MCPToolFailure> = if let root = location.root, let library = try? DocsLibrary(
            root: root,
            examplesRoot: location.examplesRoot
        ) {
            .success(Loaded(library: library, index: DocsIndex(library: library)))
        } else {
            .failure(Self.unavailable)
        }
        loaded = result
        return try result.get()
    }
}
