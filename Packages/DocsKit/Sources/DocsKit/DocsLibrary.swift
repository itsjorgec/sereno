import Foundation

/// A sidebar section and its visible pages, in order.
public struct DocSection: Sendable, Hashable, Identifiable {
    public var name: String
    public var pages: [DocPage]

    public var id: String {
        name
    }
}

/// Where a link inside Help goes once resolved: a page (by its real id, aliases followed) and maybe a heading.
public struct DocRoute: Sendable, Hashable {
    public var pageID: String
    public var anchor: String?

    public init(pageID: String, anchor: String? = nil) {
        self.pageID = pageID
        self.anchor = anchor
    }
}

/// Every page under a docs root, indexed (ADR 0043 §1–§3). Reading is synchronous file I/O: build it once, off the
/// main actor, and share the value.
public struct DocsLibrary: Sendable {
    /// Sections in the order the sidebar shows them; a section not listed here follows them, by name.
    public static let sectionOrder = ["Getting started", "Actions", "Templates", "Guides", "Security", "Reference"]
    /// The section of a file at the root with no `section` key.
    public static let rootSection = "Guides"
    /// Folders never read as pages (assets).
    public static let assetDirectories: Set<String> = ["images"]
    /// The largest image that loads (ADR 0043 §9).
    public static let maximumImageBytes = 5 * 1024 * 1024

    /// The docs root (the bundle's `guides/`, or `docs/guides` in the repository); nil for an in-memory library.
    public let root: URL?
    /// The skill examples folder (the bundle's `examples/`); nil when not provided.
    public let examplesRoot: URL?
    /// Every page, hidden ones included, in sidebar order.
    public let pages: [DocPage]
    /// The sidebar: sections with their visible pages. Empty sections are left out.
    public let sections: [DocSection]
    /// What loading found wrong: front matter, duplicate ids or aliases, symlinks, unreadable files.
    public let loadIssues: [DocIssue]

    private let byID: [String: Int]
    private let byAlias: [String: Int]

    /// Reads every page under `root`: each `*.md` file, except files or folders whose name starts with `_` or `.`,
    /// and anything under an `images/` folder. Symbolic links are never followed (each is a load issue).
    public init(root: URL, examplesRoot: URL? = nil) throws {
        let fileManager = FileManager.default
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: base.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: root.path])
        }
        var files: [(String, String)] = []
        var issues: [DocIssue] = []
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        let enumerator = fileManager.enumerator(at: base, includingPropertiesForKeys: keys, options: [])
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        while let url = enumerator?.nextObject() as? URL {
            let full = url.standardizedFileURL.path
            guard full.hasPrefix(prefix) else { continue }
            let relative = String(full.dropFirst(prefix.count))
            let name = url.lastPathComponent
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                issues.append(DocIssue(.symlink, path: relative, "symbolic links are not allowed in the docs tree"))
                continue
            }
            if values?.isDirectory == true {
                if name.hasPrefix("_") || name.hasPrefix(".") || Self.assetDirectories.contains(name) {
                    enumerator?.skipDescendants()
                }
                continue
            }
            guard name.hasSuffix(".md"), !name.hasPrefix("_"), !name.hasPrefix(".") else { continue }
            guard let data = fileManager.contents(atPath: url.path), let text = String(data: data, encoding: .utf8)
            else {
                issues.append(DocIssue(.unreadable, path: relative, "the file is not readable UTF-8"))
                continue
            }
            files.append((relative, text))
        }
        self.init(files: files, root: base, examplesRoot: examplesRoot?.standardizedFileURL, extraIssues: issues)
    }

    /// A library over in-memory files (`path` relative to the root, with `.md`), for tests and previews.
    public init(files: [String: String]) {
        self.init(files: files.map { ($0.key, $0.value) }, root: nil, examplesRoot: nil, extraIssues: [])
    }

    private init(files: [(String, String)], root: URL?, examplesRoot: URL?, extraIssues: [DocIssue]) {
        self.root = root
        self.examplesRoot = examplesRoot
        let parsed = files.map { DocPage(path: $0.0, source: $0.1) }
        let sorted = parsed.sorted(by: Self.sidebarOrder)
        pages = sorted

        var issues = extraIssues
        var byID: [String: Int] = [:]
        for (index, page) in sorted.enumerated() {
            for issue in page.frontMatterIssues {
                issues.append(DocIssue(.frontMatter, path: page.path, issue.description))
            }
            if let other = byID[page.id] {
                issues.append(DocIssue(
                    .duplicateID,
                    path: page.path,
                    "page id '\(page.id)' is also \(sorted[other].path)"
                ))
            } else {
                byID[page.id] = index
            }
        }
        var byAlias: [String: Int] = [:]
        for (index, page) in sorted.enumerated() {
            for alias in page.aliases {
                if let owner = byID[alias] {
                    issues.append(DocIssue(
                        .duplicateAlias, path: page.path, "alias '\(alias)' is the id of \(sorted[owner].path)"
                    ))
                } else if let owner = byAlias[alias] {
                    issues.append(DocIssue(
                        .duplicateAlias, path: page.path, "alias '\(alias)' is also an alias of \(sorted[owner].path)"
                    ))
                } else {
                    byAlias[alias] = index
                }
            }
        }
        self.byID = byID
        self.byAlias = byAlias
        loadIssues = issues.sorted { ($0.path, $0.message) < ($1.path, $1.message) }

        var sections: [DocSection] = []
        for page in sorted where !page.hidden {
            if sections.last?.name == page.section {
                sections[sections.count - 1].pages.append(page)
            } else {
                sections.append(DocSection(name: page.section, pages: [page]))
            }
        }
        self.sections = sections
    }

    // MARK: - Lookup

    /// The page with this id, or the page that lists it as an alias.
    public func page(id: String) -> DocPage? {
        if let index = byID[id] ?? byAlias[id] {
            return pages[index]
        }
        return nil
    }

    /// Where a link on `page` leads inside Help: a page target (aliases followed) or a same-page anchor. Nil for an
    /// unknown page or anchor and for every target that does not stay inside Help (external, source, example,
    /// rejected).
    public func resolve(_ target: DocLinkTarget, from page: DocPage) -> DocRoute? {
        switch target {
        case let .page(id, anchor):
            guard let destination = self.page(id: id) else { return nil }
            if let anchor, !destination.anchors.contains(where: { $0.anchor == anchor }) {
                return nil
            }
            return DocRoute(pageID: destination.id, anchor: anchor)
        case let .anchor(anchor):
            guard page.anchors.contains(where: { $0.anchor == anchor }) else { return nil }
            return DocRoute(pageID: page.id, anchor: anchor)
        default:
            return nil
        }
    }

    /// The file an image loads from: inside the root, a regular file (never a symbolic link), at most
    /// ``maximumImageBytes``. Nil otherwise, and always for an in-memory library. Pixel limits are the renderer's.
    public func imageURL(for source: DocImageSource) -> URL? {
        guard case let .bundled(path) = source, let root else { return nil }
        return Self.containedFile(path, in: root, maximumBytes: Self.maximumImageBytes)
    }

    /// The bundled copy of a skill example linked by ``DocLinkTarget/example(name:)``.
    public func exampleURL(name: String) -> URL? {
        guard let examplesRoot else { return nil }
        return Self.containedFile(name, in: examplesRoot, maximumBytes: DocMarkdown.maximumPageBytes)
    }

    static func containedFile(_ relative: String, in root: URL, maximumBytes: Int) -> URL? {
        guard let components = DocLinks.normalize(relative.split(separator: "/").map(String.init)),
              !components.isEmpty
        else { return nil }
        let url = components.reduce(root) { $0.appendingPathComponent($1) }
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]),
              values.isSymbolicLink != true, values.isRegularFile == true, (values.fileSize ?? 0) <= maximumBytes
        else { return nil }
        return url
    }

    // MARK: - Order

    static func sectionRank(_ name: String) -> Int {
        sectionOrder.firstIndex(of: name) ?? sectionOrder.count
    }

    static func sidebarOrder(_ lhs: DocPage, _ rhs: DocPage) -> Bool {
        let lhsRank = sectionRank(lhs.section)
        let rhsRank = sectionRank(rhs.section)
        if lhsRank != rhsRank {
            return lhsRank < rhsRank
        }
        if lhs.section != rhs.section {
            return lhs.section.localizedStandardCompare(rhs.section) == .orderedAscending
        }
        switch (lhs.order, rhs.order) {
        case let (left?, right?) where left != right: return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        default: break
        }
        let byTitle = lhs.title.localizedStandardCompare(rhs.title)
        if byTitle != .orderedSame {
            return byTitle == .orderedAscending
        }
        return lhs.id < rhs.id
    }
}
