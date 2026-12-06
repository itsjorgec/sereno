// DocsModel — the Docs section's state (ADR 0043 §5, D-171 to D-177): the bundled pages (read once, off the main
// actor), the search index, the page shown, the search field and its results, the folded sections, the heading to
// tint after a Learn more, and the one remembered value, `ui.docs.lastPage` (UserDefaults, per Mac; never in the
// database or a backup, ADR 0043 §5). The page shown is part of the window's Back / Forward history through
// `AppModel.currentPlace` (`NavigationPlace.docs`); nothing here touches the history itself.

import DocsKit
import Foundation
import Observation

/// Where the bundled pages are (the composition root's `Contents/Resources/guides` and `examples`) and the version
/// the footer names (ADR 0043 §2).
public struct DocsSource: Sendable, Hashable {
    public var root: URL?
    public var examplesRoot: URL?
    public var appVersion: String

    public init(root: URL?, examplesRoot: URL?, appVersion: String) {
        self.root = root
        self.examplesRoot = examplesRoot
        self.appVersion = appVersion
    }

    /// No pages (previews and tests that do not read Docs).
    public static let none = DocsSource(root: nil, examplesRoot: nil, appVersion: "")
}

/// A heading to scroll to and tint (D-174); a new value each time, so asking for the same heading twice tints again.
struct DocHighlight: Equatable {
    let anchor: String
    let id = UUID()
}

@MainActor
@Observable
final class DocsModel {
    enum Phase: Equatable {
        case loading
        case loaded
        /// The bundle carries no pages (a build without the folder, a preview).
        case unavailable
    }

    static let lastPageKey = "ui.docs.lastPage"

    private(set) var phase: Phase = .loading
    private(set) var library: DocsLibrary?
    private(set) var index: DocsIndex?
    /// The page shown: an id as written (an alias resolves through `page`). Never empty, so the window's history
    /// has one place for Docs from the start.
    private(set) var pageID: String
    /// The heading a link or Learn more asked for; the page view scrolls there and tints it.
    private(set) var highlight: DocHighlight?
    /// "Search Docs".
    var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            updateResults()
        }
    }

    private(set) var results: [DocSearchResult] = []
    /// The highlighted result (↑ ↓ move it, ↩ opens it).
    var selectedResult = 0
    /// Sections the user folded; all open by default (D-177).
    var collapsedSections: Set<String> = []
    /// Bumped by ⌘F in Docs; the search field takes focus when it changes.
    private(set) var searchFocusRequest = 0
    let source: DocsSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(source: DocsSource, defaults: UserDefaults) {
        self.source = source
        self.defaults = defaults
        pageID = defaults.string(forKey: Self.lastPageKey).flatMap { $0.isEmpty ? nil : $0 } ?? DocTopic.startPageID
    }

    /// A model over an in-memory library (tests, previews).
    init(library: DocsLibrary, defaults: UserDefaults, appVersion: String = "") {
        source = DocsSource(root: nil, examplesRoot: nil, appVersion: appVersion)
        self.defaults = defaults
        pageID = defaults.string(forKey: Self.lastPageKey).flatMap { $0.isEmpty ? nil : $0 } ?? DocTopic.startPageID
        adopt(library)
    }

    // MARK: - Loading

    /// Reads the bundled pages once, off the main actor, and builds the index (ADR 0043 §5).
    func start() {
        guard loadTask == nil, library == nil else { return }
        guard let root = source.root else {
            phase = .unavailable
            return
        }
        let examples = source.examplesRoot
        loadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (DocsLibrary, DocsIndex)? in
                guard let library = try? DocsLibrary(root: root, examplesRoot: examples) else { return nil }
                return (library, DocsIndex(library: library))
            }.value
            guard let self else { return }
            if let loaded {
                library = loaded.0
                index = loaded.1
                phase = .loaded
                updateResults()
            } else {
                phase = .unavailable
            }
        }
    }

    /// Waits for `start()` to finish (tests).
    func waitUntilLoaded() async {
        await loadTask?.value
    }

    private func adopt(_ library: DocsLibrary) {
        self.library = library
        index = DocsIndex(library: library)
        phase = .loaded
    }

    // MARK: - The page

    /// The page shown, aliases followed; nil until loaded, or when the id is not in this version (the not-found page).
    var page: DocPage? {
        library?.page(id: pageID)
    }

    /// Loaded, and the page shown is not in this version (D-177's not-found page).
    var isNotFound: Bool {
        phase != .loading && page == nil
    }

    /// The sections of the page list, in DocsKit's order.
    var sections: [DocSection] {
        library?.sections ?? []
    }

    /// The title a place names in Back / Forward tooltips.
    func title(of id: String) -> String {
        library?.page(id: id)?.title ?? "Docs"
    }

    /// Shows a page (and scrolls to `route.anchor` with the D-174 tint). The page is remembered for the next visit.
    func show(_ route: DocRoute) {
        let id = library?.page(id: route.pageID)?.id ?? route.pageID
        pageID = id
        highlight = route.anchor.map { DocHighlight(anchor: $0) }
        defaults.set(id, forKey: Self.lastPageKey)
    }

    /// Back / Forward reopening a page: no scroll target.
    func restore(pageID id: String) {
        guard id != pageID else { return }
        show(DocRoute(pageID: id))
    }

    /// The tint has run its course.
    func clearHighlight(_ highlight: DocHighlight) {
        if self.highlight == highlight {
            self.highlight = nil
        }
    }

    /// Where a link on the page shown leads inside Docs; nil for a target that leaves Docs or does not exist.
    func route(for target: DocLinkTarget) -> DocRoute? {
        guard let library else { return nil }
        if let page, let route = library.resolve(target, from: page) {
            return route
        }
        // An unknown page still opens, as the not-found page (D-177); an unknown anchor opens the page's top.
        switch target {
        case let .page(id, _):
            return DocRoute(pageID: library.page(id: id)?.id ?? id)
        default:
            return nil
        }
    }

    // MARK: - Search (D-173)

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func updateResults() {
        results = index?.search(searchText, limit: DesignTokens.Metrics.Docs.searchResultLimit) ?? []
        selectedResult = 0
    }

    /// ↑ ↓ in the search field.
    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else { return }
        selectedResult = min(max(selectedResult + delta, 0), results.count - 1)
    }

    /// ↩ in the search field, or a click on a result: opens that page at the heading it hit.
    func openResult(at position: Int? = nil) -> DocRoute? {
        let index = position ?? selectedResult
        guard results.indices.contains(index) else { return nil }
        let result = results[index]
        return DocRoute(pageID: result.pageID, anchor: result.anchor)
    }

    /// ⎋ in the search field: clears it, the tree comes back.
    func clearSearch() {
        searchText = ""
    }

    /// ⌘F in Docs (D-172).
    func requestSearchFocus() {
        searchFocusRequest += 1
    }

    /// At most `limit` results for the ⌘K palette's Docs group (D-173).
    func paletteResults(_ query: String, limit: Int = DesignTokens.Metrics.Docs.paletteResultLimit)
        -> [DocSearchResult]
    {
        index?.search(query, limit: limit) ?? []
    }

    // MARK: - The page list

    func toggleSection(_ name: String) {
        if collapsedSections.contains(name) {
            collapsedSections.remove(name)
        } else {
            collapsedSections.insert(name)
        }
    }

    // MARK: - Files

    /// An image's bundled file, or nil (missing, too large, outside the root, a symlink).
    func imageURL(for source: DocImageSource) -> URL? {
        library?.imageURL(for: source)
    }

    /// A linked skill example's JSON text, from the bundled `examples/` copy.
    func exampleText(name: String) -> String? {
        guard let url = library?.exampleURL(name: name), let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
