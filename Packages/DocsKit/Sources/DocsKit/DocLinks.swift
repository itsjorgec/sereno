import Foundation

/// The link and image rules of ADR 0043 §6 and §9, as pure functions of the destination and the page it is on.
public enum DocLinks {
    /// The docs root's path in the repository. Relative links that climb out of the root are read against it.
    public static let rootRepositoryPath = "docs/guides"
    /// Where the sereno-flows skill's examples live in the repository (bundled as `examples/`).
    public static let examplesRepositoryPath = ".claude/skills/sereno-flows/references/examples"
    /// Image file types that load.
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic"]

    /// What `destination`, written on the page with id `pageID`, points to.
    public static func target(of destination: String, onPage pageID: String) -> DocLinkTarget {
        let raw = destination.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return .rejected(.empty) }
        if raw.hasPrefix("#") {
            let anchor = String(raw.dropFirst())
            return anchor.isEmpty ? .rejected(.empty) : .anchor(anchor.removingPercentEncoding ?? anchor)
        }
        if let scheme = scheme(of: raw) {
            guard scheme == "https" else { return .rejected(.scheme(scheme)) }
            guard let url = URL(string: raw), let host = url.host(), !host.isEmpty else {
                return .rejected(.unparseable)
            }
            return .external(url)
        }
        if raw.hasPrefix("/") {
            return .rejected(.absolutePath)
        }
        return relativeTarget(raw, onPage: pageID)
    }

    /// A relative reference: a page inside the root, or a file of the repository outside it.
    private static func relativeTarget(_ raw: String, onPage pageID: String) -> DocLinkTarget {
        var path = raw
        var anchor: String?
        if let hash = path.firstIndex(of: "#") {
            let fragment = String(path[path.index(after: hash)...])
            anchor = fragment.isEmpty ? nil : (fragment.removingPercentEncoding ?? fragment)
            path = String(path[..<hash])
        }
        if let query = path.firstIndex(of: "?") {
            path = String(path[..<query])
        }
        guard let decoded = path.removingPercentEncoding else { return .rejected(.unparseable) }
        let pageDirectory = pageID.split(separator: "/").dropLast().map(String.init)
        if let inside = normalize(pageDirectory + decoded.split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init))
        {
            guard decoded.hasSuffix(".md"), let last = inside.last, last != ".md" else { return .rejected(.notAPage) }
            let id = inside.joined(separator: "/")
            return .page(id: String(id.dropLast(3)), anchor: anchor)
        }
        let rootComponents = rootRepositoryPath.split(separator: "/").map(String.init)
        guard let repository = normalize(rootComponents + pageDirectory + decoded.split(separator: "/")
            .map(String.init))
        else { return .rejected(.outsideRepository) }
        let repositoryPath = repository.joined(separator: "/")
        let examplesPrefix = examplesRepositoryPath + "/"
        if repositoryPath.hasPrefix(examplesPrefix), repositoryPath.hasSuffix(".json") {
            return .example(name: String(repositoryPath.dropFirst(examplesPrefix.count)))
        }
        return .source(path: repositoryPath, anchor: anchor)
    }

    /// Where an image written on the page with id `pageID` loads from.
    public static func imageSource(of destination: String, onPage pageID: String) -> DocImageSource {
        let raw = destination.trimmingCharacters(in: .whitespaces)
        if raw.isEmpty || raw.contains("#") || raw.contains("?") {
            return .rejected(destination: destination, reason: .unparseable)
        }
        if scheme(of: raw) != nil || raw.hasPrefix("//") {
            return .rejected(destination: destination, reason: .remote)
        }
        if raw.hasPrefix("/") {
            return .rejected(destination: destination, reason: .outsideRoot)
        }
        guard let decoded = raw.removingPercentEncoding else {
            return .rejected(destination: destination, reason: .unparseable)
        }
        let pageDirectory = pageID.split(separator: "/").dropLast().map(String.init)
        guard let inside = normalize(pageDirectory + decoded.split(separator: "/").map(String.init)), !inside.isEmpty
        else { return .rejected(destination: destination, reason: .outsideRoot) }
        let path = inside.joined(separator: "/")
        let ext = (path as NSString).pathExtension.lowercased()
        guard imageExtensions.contains(ext) else {
            return .rejected(destination: destination, reason: .unsupportedType)
        }
        return .bundled(path: path)
    }

    /// The lower-cased scheme of an absolute URL (`https`, `javascript`), or nil for a relative reference.
    static func scheme(of raw: String) -> String? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let candidate = raw[..<colon]
        guard let first = candidate.first, first.isASCII, first.isLetter,
              candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) })
        else { return nil }
        return candidate.lowercased()
    }

    /// Resolves `.` and `..`; nil when the path climbs above its first component's parent.
    static func normalize(_ components: [String]) -> [String]? {
        var out: [String] = []
        for component in components {
            switch component {
            case "", ".": continue
            case "..":
                guard !out.isEmpty else { return nil }
                out.removeLast()
            default: out.append(component)
            }
        }
        return out
    }

    /// Whether a link's visible text reads as an address on a different host from its target (ADR 0043 §9).
    static func disguises(text: String, target: URL) -> Bool {
        let visible = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !visible.isEmpty, !visible.contains(where: \.isWhitespace), visible.contains(".") else { return false }
        let hasScheme = scheme(of: visible) != nil
        let candidate = hasScheme ? visible : "https://" + visible
        guard let shown = URL(string: candidate)?.host(), shown.contains("."), let actual = target.host() else {
            return false
        }
        // Without a scheme, only text that clearly reads as a host counts ("www.x.y", "x.com"), so a name with a
        // dot ("Node.js") is not mistaken for an address.
        if !hasScheme {
            let tld = shown.split(separator: ".").last.map { String($0).lowercased() } ?? ""
            guard shown.lowercased().hasPrefix("www.") || commonTopLevelDomains.contains(tld) else { return false }
        }
        return bareHost(shown) != bareHost(actual)
    }

    private static let commonTopLevelDomains: Set<String> = [
        "com", "org", "net", "io", "dev", "app", "co", "ai", "me", "info", "edu", "gov", "us", "uk", "de", "es",
        "fr", "ca", "au", "jp", "cloud", "site", "xyz",
    ]

    private static func bareHost(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }
}
