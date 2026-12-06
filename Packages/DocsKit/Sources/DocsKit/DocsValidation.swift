import Foundation

/// One thing wrong with the docs tree. The app shows pages anyway; the drift tests fail on any issue (ADR 0043 §10).
public struct DocIssue: Sendable, Hashable, CustomStringConvertible {
    public enum Code: String, Sendable, Hashable, CaseIterable {
        case frontMatter = "front_matter"
        case duplicateID = "duplicate_id"
        case duplicateAlias = "duplicate_alias"
        case symlink
        case unreadable
        case missingTitle = "missing_title"
        case brokenLink = "broken_link"
        case missingAnchor = "missing_anchor"
        case rejectedLink = "rejected_link"
        case missingImage = "missing_image"
        case rejectedImage = "rejected_image"
        case imageWithoutAlt = "image_without_alt"
        case invalidExample = "invalid_example"
        case credentialShaped = "credential_shaped"
    }

    public var code: Code
    /// The file the issue is in, relative to the docs root.
    public var path: String
    public var message: String

    public init(_ code: Code, path: String, _ message: String) {
        self.code = code
        self.path = path
        self.message = message
    }

    public var description: String {
        "\(path): \(code.rawValue): \(message)"
    }
}

public extension DocsLibrary {
    /// Every drift issue: the load issues, then per page a missing title, links that do not resolve (pages,
    /// aliases, anchors; source files and skill examples when their folder is known), rejected links and images,
    /// images that are missing or lack alt text, `json sereno-example` blocks that are not JSON, and
    /// credential-shaped strings.
    ///
    /// `repositoryRoot`, when given, is the checkout the docs root sits in (`docs/guides` below it): links that leave
    /// the root must then name a file that exists, and skill examples are looked up there when ``examplesRoot`` is
    /// nil. Without it those two link kinds are not checked.
    func validate(repositoryRoot: URL? = nil) -> [DocIssue] {
        var issues = loadIssues
        for page in pages {
            if !page.hasExplicitTitle {
                issues.append(DocIssue(.missingTitle, path: page.path, "no `title` in front matter and no `#` heading"))
            }
            issues += linkIssues(page, repositoryRoot: repositoryRoot)
            issues += imageIssues(page)
            for (index, json) in page.examples.enumerated() {
                let data = Data(json.utf8)
                if (try? JSONSerialization.jsonObject(with: data)) == nil {
                    issues.append(DocIssue(
                        .invalidExample, path: page.path, "sereno-example block \(index + 1) is not valid JSON"
                    ))
                }
            }
            for match in Self.credentialShapedStrings(in: page.markdown) {
                issues.append(DocIssue(.credentialShaped, path: page.path, "a \(match) appears in the page"))
            }
        }
        return issues
    }

    /// The kinds of credential-shaped string found in `text` (ADR 0043 §10): a Slack bot token (`xoxb-` and
    /// digits), a GitHub token (`ghp_`), an `sk-` key, a JWT-shaped triple, a long hex run after `secret`.
    static func credentialShapedStrings(in text: String) -> [String] {
        credentialPatterns.compactMap { name, regex in
            regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil ? nil : name
        }
    }

    private func linkIssues(_ page: DocPage, repositoryRoot: URL?) -> [DocIssue] {
        page.links.compactMap { link in
            linkProblem(link, on: page, repositoryRoot: repositoryRoot)
                .map { DocIssue($0.0, path: page.path, "'\(link.destination)': \($0.1)") }
        }
    }

    // One case per link target kind.
    // swiftlint:disable:next cyclomatic_complexity
    private func linkProblem(_ link: DocLink, on page: DocPage, repositoryRoot: URL?) -> (DocIssue.Code, String)? {
        switch link.target {
        case let .page(id, anchor):
            guard let target = self.page(id: id) else { return (.brokenLink, "no page '\(id)'") }
            if let anchor, !target.anchors.contains(where: { $0.anchor == anchor }) {
                return (.missingAnchor, "no heading '#\(anchor)'")
            }
        case let .anchor(anchor):
            if !page.anchors.contains(where: { $0.anchor == anchor }) {
                return (.missingAnchor, "no heading '#\(anchor)'")
            }
        case let .source(path, _):
            guard let repositoryRoot else { return nil }
            let url = path.split(separator: "/").reduce(repositoryRoot) { $0.appendingPathComponent(String($1)) }
            if !FileManager.default.fileExists(atPath: url.path) {
                return (.brokenLink, "no file '\(path)' in the repository")
            }
        case let .example(name):
            let folder = examplesRoot ?? repositoryRoot.map {
                DocLinks.examplesRepositoryPath.split(separator: "/")
                    .reduce($0) { $0.appendingPathComponent(String($1)) }
            }
            guard let folder else { return nil }
            if Self.containedFile(name, in: folder, maximumBytes: DocMarkdown.maximumPageBytes) == nil {
                return (.brokenLink, "no skill example '\(name)'")
            }
        case let .rejected(reason):
            return (.rejectedLink, "\(reason)")
        case .external:
            return nil
        }
        return nil
    }

    private func imageIssues(_ page: DocPage) -> [DocIssue] {
        var issues: [DocIssue] = DocText.imagesWithoutAlt(in: page.markdown).map {
            DocIssue(.imageWithoutAlt, path: page.path, "image '\($0)' has no alt text")
        }
        for (source, alt) in page.images {
            switch source {
            case let .bundled(path):
                if alt.trimmingCharacters(in: .whitespaces).isEmpty {
                    issues.append(DocIssue(.imageWithoutAlt, path: page.path, "image '\(path)' has no alt text"))
                }
                if root != nil, imageURL(for: source) == nil {
                    issues.append(DocIssue(
                        .missingImage, path: page.path,
                        "image '\(path)' is missing, a symbolic link or over \(Self.maximumImageBytes / 1_048_576) MB"
                    ))
                }
            case let .rejected(destination, reason):
                issues.append(DocIssue(.rejectedImage, path: page.path, "image '\(destination)': \(reason)"))
            }
        }
        return issues
    }

    /// The patterns are built from pieces so this file does not itself look like it holds a token.
    private static let credentialPatterns: [(String, NSRegularExpression)] = [
        ("Slack token", "xox" + "b-[0-9]+"),
        ("GitHub token", "gh" + "p_[A-Za-z0-9]{20,}"),
        ("sk- key", "\\bs" + "k-[A-Za-z0-9_-]{20,}"),
        ("JWT", "\\bey" + "J[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}"),
        ("hex secret", "(?i)secret[^\\n]{0,40}?\\b[0-9a-f]{32,}\\b"),
    ].compactMap { name, pattern in
        (try? NSRegularExpression(pattern: pattern)).map { (name, $0) }
    }
}
