// DashboardListModel — the Dashboards list page (D-72, D-102, D-106): the stored dashboards as sortable rows (Name ·
// Panels · Last updated · Description) with the table's selection and dragged column widths, the Add dashboard
// sheet's slug rules, and Rename, Duplicate, Delete and Import (D-127). Changes to the dashboard `DashboardModel`
// has open go through it (rename edits its document, delete and a replacing import discard it), so a pending
// autosave never writes back an old name or a deleted or replaced dashboard. Home is created on the first load only
// (`homeSeedKey`), so a user who deletes every dashboard
// keeps an empty list; "Automation health" is seeded once per database the same way (D-124,
// `DashboardStore.seedAutomationHealth()`), then is an ordinary dashboard. With more than one home (ADR 0041 §7,
// D-160) the list shows the selected home's dashboards and the All-homes ones (tagged), a new dashboard defaults to
// the selected home, and the row menu's Home submenu moves a dashboard between one home and All homes.

import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import Observation

/// Where the Dashboards section is: the list page or one open dashboard (D-72). `AppModel.dashboardRoute` keeps it
/// across section switches.
public enum DashboardRoute: Sendable, Hashable {
    case list
    case open(Slug)
}

@MainActor
@Observable
public final class DashboardListModel {
    public enum Phase: Sendable, Hashable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    /// The list's sortable columns, in display order (D-72).
    public enum Column: String, CaseIterable, Sendable, Hashable {
        case name
        case panels
        case updated
        case description

        public var title: String {
            switch self {
            case .name: "Name"
            case .panels: "Panels"
            case .updated: "Last updated"
            case .description: "Description"
            }
        }
    }

    public struct Sort: Sendable, Hashable {
        public var column: Column
        public var ascending: Bool

        public init(column: Column, ascending: Bool) {
            self.column = column
            self.ascending = ascending
        }
    }

    /// The list's sheets: Add dashboard, Rename…, Delete….
    public enum Sheet: Identifiable, Sendable, Hashable {
        case add
        case rename(DashboardSummary)
        case delete(DashboardSummary)

        public var id: String {
            switch self {
            case .add: "add"
            case let .rename(summary): "rename:\(summary.slug)"
            case let .delete(summary): "delete:\(summary.slug)"
            }
        }
    }

    public private(set) var phase: Phase = .idle
    public private(set) var summaries: [DashboardSummary] = []
    /// Every known home (D-160's Home menus); empty with no home.
    public private(set) var homes: [DashboardHome] = []
    /// The window's selected home when the list last loaded; the list shows its dashboards and the All-homes ones.
    public private(set) var selectedHome: HomeID?
    /// The table's sort (D-102); the header's chevron follows it. Name ascending until a header is clicked.
    public var sort = Sort(column: .name, ascending: true)
    public var sheet: Sheet?
    /// A failed Duplicate or a failed reload, shown as a banner.
    public var errorMessage: String?
    /// The header's search: matches the name or description, case-insensitively (D-78).
    public var search = ""
    /// The Filter chips (D-103), ANDed with the search; kept like the search, not persisted.
    public var filters: [RowFilter] = []
    /// The selected dashboard (D-106); kept for the window's life like the sort.
    public var selection: Slug?
    /// Column widths the user dragged, by column id (D-106); kept for the window's life.
    public var columnWidths: [String: CGFloat] = [:]
    /// The clock the "Last updated" text and the date filters read (tests fix it).
    @ObservationIgnored var now: @MainActor () -> Date = { Date() }
    /// The list's open header menu (D-106); `DashboardListView` hosts it, the header buttons and chips use it.
    @ObservationIgnored let headerMenus = TableHeaderMenuCenter()

    /// The `UserDefaults` key that records Home was seeded once (D-72).
    static let homeSeedKey = "ui.dashboards.homeSeeded"
    /// The slug a name with no letters or digits derives to.
    static let fallbackSlug: Slug = "dashboard"

    @ObservationIgnored let store: any DashboardStore
    @ObservationIgnored let section: DashboardModel?
    @ObservationIgnored let defaults: UserDefaults?
    @ObservationIgnored private var seededThisSession = false
    @ObservationIgnored private var automationHealthAsked = false
    /// The window's selected home (`AppModel.selectedHomeID`), read on every load so the list follows the picker at
    /// once, a missing home selected for the session included (D-162); `nil` reads the stored selection instead.
    @ObservationIgnored var windowHome: (@MainActor () -> HomeID?)?

    /// `section` is the open-dashboard model whose document list changes must respect; `defaults` remembers that
    /// Home was seeded (`nil`: once per model, for tests and previews).
    public init(store: any DashboardStore, section: DashboardModel? = nil, defaults: UserDefaults? = nil) {
        self.store = store
        self.section = section
        self.defaults = defaults
    }

    /// `summaries` whose name or description contains `search` (trimmed, case-insensitive); all of them when empty.
    nonisolated static func filter(_ summaries: [DashboardSummary], search: String) -> [DashboardSummary] {
        let term = search.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return summaries }
        return summaries.filter {
            $0.name.localizedCaseInsensitiveContains(term)
                || ($0.description?.localizedCaseInsensitiveContains(term) ?? false)
        }
    }

    /// Whether the Home setting shows: only with more than one present home (D-160; one home behaves as today).
    public var showsHomes: Bool {
        homes.count(where: { !$0.isMissing }) > 1
    }

    /// The menu title of a dashboard's home: the home's name, "All homes" for `nil`.
    public func homeTitle(_ home: HomeID?) -> String {
        guard let home else { return Self.allHomesTitle }
        return homes.first { $0.id == home }?.name ?? "Missing home"
    }

    /// The tag after an All-homes dashboard's name and the Home menu's last item (D-160).
    public static let allHomesTitle = "All homes"

    /// The rows after the search and the Filter chips, in the current sort.
    public var sortedSummaries: [DashboardSummary] {
        sortedSummaries(at: now())
    }

    /// The table's rows: `sortedSummaries` with their cell text worked out at the same `now` (D-106).
    var rows: [DashboardListRow] {
        let now = now()
        let tags = showsHomes
        return sortedSummaries(at: now).map { DashboardListRow($0, now: now, tagsAllHomes: tags) }
    }

    private func sortedSummaries(at now: Date) -> [DashboardSummary] {
        Self.sorted(Self.filter(Self.filter(summaries, search: search), by: filters, now: now), by: sort)
    }

    /// Whether a search or a filter narrows the list (the count reads "M of N").
    public var isNarrowed: Bool {
        SectionCount.isSearching(search) || !filters.isEmpty
    }

    /// The Filter editor's columns, as the headers read.
    nonisolated static let filterColumns: [TableFilterColumn] = [
        TableFilterColumn(id: Column.name.rawValue, title: Column.name.title, type: .text),
        TableFilterColumn(id: Column.panels.rawValue, title: Column.panels.title, type: .number),
        TableFilterColumn(id: Column.updated.rawValue, title: Column.updated.title, type: .datetime),
        TableFilterColumn(id: Column.description.rawValue, title: Column.description.title, type: .text),
    ]

    /// `summary`'s value for a filter column; a blank description (shown "—") is empty.
    nonisolated static func filterValue(of summary: DashboardSummary, column: String) -> TableFilterValue {
        switch Column(rawValue: column) {
        case .name: .text(summary.name)
        case .panels: .number(Double(summary.panelCount))
        case .updated: .date(summary.updatedAt)
        case .description: .text(summary.description?.nilIfBlank)
        case nil: .none
        }
    }

    /// `summaries` that pass every filter (D-103), matched at `now`, in their order.
    nonisolated static func filter(
        _ summaries: [DashboardSummary], by filters: [RowFilter], now: Date
    ) -> [DashboardSummary] {
        TableFilterMatcher.filter(summaries, by: filters, columns: filterColumns, now: now, value: filterValue)
    }

    // MARK: Header menus (D-106)

    /// A header menu's (or the Filter editor's) value list: over the dashboards the search leaves, under the query's
    /// other filters, worked out off the main actor.
    func headerValues(_ query: TableValueQuery) async -> TableValueList {
        await Self.values(Self.filter(summaries, search: search), query: query, now: now())
    }

    nonisolated static func values(
        _ summaries: [DashboardSummary], query: TableValueQuery, now: Date
    ) async -> TableValueList {
        await SectionTableHeaderMenu.values(
            summaries, query: query, now: now, columns: filterColumns, value: { filterValue(of: $0, column: $1) }
        )
    }

    /// A header menu's Apply: `replacements` replace every filter on `column` (the chips show the result).
    func replaceFilters(on column: String, with replacements: [RowFilter]) {
        filters = SectionTableHeaderMenu.replacing(filters, on: column, with: replacements)
    }

    /// `summaries` ordered by `sort` (D-102); ties fall back to the name, then the slug, ascending in both directions.
    nonisolated static func sorted(_ summaries: [DashboardSummary], by sort: Sort) -> [DashboardSummary] {
        summaries.sorted { lhs, rhs in
            let order = compare(lhs, rhs, by: sort.column)
            if order != .orderedSame {
                return sort.ascending ? order == .orderedAscending : order == .orderedDescending
            }
            return (lhs.name.localizedLowercase, lhs.slug) < (rhs.name.localizedLowercase, rhs.slug)
        }
    }

    nonisolated static func compare(
        _ lhs: DashboardSummary, _ rhs: DashboardSummary, by column: Column
    ) -> ComparisonResult {
        switch column {
        case .name:
            lhs.name.localizedStandardCompare(rhs.name)
        case .panels:
            lhs.panelCount == rhs.panelCount ? .orderedSame
                : lhs.panelCount < rhs.panelCount ? .orderedAscending : .orderedDescending
        case .updated:
            lhs.updatedAt.compare(rhs.updatedAt)
        case .description:
            // Empty descriptions sort after every written one when ascending (first when descending).
            switch (lhs.description?.nilIfBlank, rhs.description?.nilIfBlank) {
            case (nil, nil): .orderedSame
            case (nil, _): .orderedDescending
            case (_, nil): .orderedAscending
            case let (left?, right?): left.localizedStandardCompare(right)
            }
        }
    }

    // MARK: Load

    /// Saves the open dashboard's pending edits, seeds Home the first time, then reloads the rows.
    public func load() async {
        if summaries.isEmpty {
            phase = .loading
        }
        await section?.flush()
        do {
            if !homeSeeded {
                _ = try await store.ensureHome()
                markHomeSeeded()
            }
            await seedAutomationHealthOnce()
            await loadHomes()
            summaries = try await store.list(home: listedHome)
            phase = .loaded
        } catch is CancellationError {
            return
        } catch {
            if summaries.isEmpty {
                phase = .failed(String(describing: error))
            } else {
                errorMessage = "Could not reload the dashboards: \(error)"
            }
        }
    }

    /// Re-reads the homes and the selection (the window's home picker changed): the list then shows the newly
    /// selected home's dashboards. The same as ``load()``.
    public func homeSelectionChanged() async {
        await load()
    }

    private func loadHomes() async {
        homes = await store.homes()
        if let windowHome {
            selectedHome = windowHome()
        } else {
            selectedHome = await store.selectedHome()
        }
    }

    /// The home the list is narrowed to: the selection, only while the Home setting shows (with one home every
    /// dashboard is listed, as before homes).
    private var listedHome: HomeID? {
        showsHomes ? selectedHome : nil
    }

    private var homeSeeded: Bool {
        defaults?.bool(forKey: Self.homeSeedKey) ?? seededThisSession
    }

    private func markHomeSeeded() {
        seededThisSession = true
        defaults?.set(true, forKey: Self.homeSeedKey)
    }

    /// The Automation health seed (D-124), asked once per model: the store keeps the once-per-database flag. A
    /// failed seed never blocks the list; the next model (the next launch) asks again.
    private func seedAutomationHealthOnce() async {
        guard !automationHealthAsked else { return }
        if await (try? store.seedAutomationHealth()) != nil {
            automationHealthAsked = true
        }
    }

    // MARK: Slugs

    /// The slug the Add dashboard sheet proposes for `name`: derived with the `Slug` rules, `dashboard` when the
    /// name has no letter or digit, then made unique against the listed slugs (`_2`, `_3`, …).
    public func suggestedSlug(for name: String) -> Slug {
        let hasWord = name.lowercased().unicodeScalars
            .contains { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) }
        let base = hasWord ? Slug.derive(from: name) : Self.fallbackSlug
        return base.uniqued(against: summaries.map(\.slug))
    }

    /// Why `text` cannot be the new dashboard's slug, or `nil` when it can.
    public func slugProblem(_ text: String) -> String? {
        guard let slug = Slug(rawValue: text) else {
            return "Use lower-case letters, digits and _; start with a letter."
        }
        if summaries.contains(where: { $0.slug == slug }) {
            return "A dashboard with the slug “\(slug)” already exists."
        }
        return nil
    }

    // MARK: Commands

    /// Add dashboard (D-72): an empty dashboard with `name`, `slug` and an optional description, saved, then listed.
    ///
    /// - Throws: `DashboardStoreError` for an empty name or a bad slug; `DashboardRepositoryError.slugTaken` when
    ///   another dashboard has the slug.
    @discardableResult
    public func create(
        name: String, slug text: String, description: String?, home: HomeID? = nil
    ) async throws -> Slug {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DashboardStoreError("A dashboard needs a name.") }
        guard let slug = Slug(rawValue: text) else {
            throw DashboardStoreError("Use lower-case letters, digits and _; start with a letter.")
        }
        var dashboard = Dashboard.makeEmpty(slug: slug, name: name)
        dashboard.description = description?.nilIfBlank
        dashboard.homeID = home
        try await store.save(dashboard)
        await reloadQuietly()
        return slug
    }

    /// Rename… (D-72): changes the name only; the slug stays. The open dashboard is renamed through its document.
    public func rename(_ slug: Slug, to name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw DashboardStoreError("A dashboard needs a name.") }
        if let document = section?.document, document.dashboard.slug == slug {
            document.update { $0.name = name }
            await document.save()
            if case let .failed(message) = document.saveState {
                throw DashboardStoreError(message)
            }
        } else {
            guard var dashboard = try await store.load(slug: slug) else {
                throw DashboardStoreError("The dashboard “\(slug)” no longer exists.")
            }
            dashboard.name = name
            try await store.save(dashboard)
        }
        await reloadQuietly()
    }

    /// The home a new dashboard starts with (D-160): the selected home while the Home setting shows, else All homes.
    public var defaultHomeForNew: HomeID? {
        listedHome
    }

    /// The row menu's Home (D-160): binds `slug` to `home` (`nil` = All homes). An open copy changes through its
    /// document, so its panels re-run with the new `:home` and a pending autosave keeps the change. A dashboard moved
    /// to another home leaves the list.
    public func setHome(_ slug: Slug, to home: HomeID?) async throws {
        if let section, let document = section.document, document.dashboard.slug == slug {
            section.setHome(home)
            await document.save()
            if case let .failed(message) = document.saveState {
                throw DashboardStoreError(message)
            }
        } else {
            guard var dashboard = try await store.load(slug: slug) else {
                throw DashboardStoreError("The dashboard “\(slug)” no longer exists.")
            }
            guard dashboard.homeID != home else { return }
            dashboard.homeID = home
            try await store.save(dashboard)
        }
        await reloadQuietly()
    }

    /// Duplicate (D-72): "<name> copy" under the next free slug, with new panel ids; returns the new slug.
    @discardableResult
    public func duplicate(_ slug: Slug) async throws -> Slug {
        if section?.document?.dashboard.slug == slug {
            await section?.flush()
        }
        guard let source = try await store.load(slug: slug) else {
            throw DashboardStoreError("The dashboard “\(slug)” no longer exists.")
        }
        let name = "\(source.name) copy"
        var copy = source
        copy.id = UUID()
        copy.slug = suggestedSlug(for: name)
        copy.name = name
        for index in copy.panels.indices {
            copy.panels[index].id = UUID()
        }
        try await store.save(copy)
        await reloadQuietly()
        return copy.slug
    }

    /// Import (D-127): saves `dashboard` as the import sheet built it, then lists it. With `replacing`, the stored
    /// dashboard with its slug is overwritten (same id), and an open copy of it is discarded first so a pending
    /// autosave cannot write the old one back.
    ///
    /// - Throws: `DashboardRepositoryError.slugTaken` when another dashboard took the slug meanwhile.
    public func importDashboard(_ dashboard: Dashboard, replacing: Bool) async throws {
        try await save(imported: dashboard, replacing: replacing)
    }

    /// Import of a `sereno.dashboard` (D-127, D-160): `home` is the import sheet's Home row when the user changed
    /// it (`.some(nil)` = All homes); otherwise `scope` decides, as ``importHome(for:)`` says.
    public func importDashboard(
        _ dashboard: Dashboard, replacing: Bool, scope: DashboardExportDocument.HomeScope?, home: HomeID?? = nil
    ) async throws {
        await loadHomes()
        var bound = dashboard
        bound.homeID = home ?? importHome(for: scope)
        try await save(imported: bound, replacing: replacing)
    }

    /// The home an imported dashboard starts with, the import sheet's Home row default (D-160): a `"home"` document
    /// goes where a new dashboard would (the selected home while the Home setting shows, so with one home it stays
    /// All homes as before homes); `"all"` and a version 1 file (no scope) go to All homes.
    public func importHome(for scope: DashboardExportDocument.HomeScope?) -> HomeID? {
        (scope ?? .all) == .home ? defaultHomeForNew : nil
    }

    /// Re-reads the homes and the selection without reloading the rows (the import sheet's Home row, D-160).
    public func refreshHomes() async {
        await loadHomes()
    }

    private func save(imported dashboard: Dashboard, replacing: Bool) async throws {
        if replacing {
            section?.discard(slug: dashboard.slug)
        }
        try await store.save(dashboard)
        await reloadQuietly()
    }

    /// Delete… (D-72): any dashboard, Home included; an open one is discarded first so it is not saved back.
    public func delete(_ slug: Slug) async throws {
        section?.discard(slug: slug)
        try await store.delete(slug: slug)
        if defaults?.string(forKey: AppModel.Keys.lastOpenDashboard) == slug.rawValue {
            defaults?.removeObject(forKey: AppModel.Keys.lastOpenDashboard)
        }
        summaries.removeAll { $0.slug == slug }
        await reloadQuietly()
    }

    private func reloadQuietly() async {
        if let list = try? await store.list(home: listedHome) {
            summaries = list
            phase = .loaded
        }
    }
}

/// The Description column's text without the blank (`""` for none); the order itself is `DashboardListModel.compare`.
extension DashboardSummary {
    var descriptionKey: String {
        description?.nilIfBlank ?? ""
    }
}

private extension String {
    /// `nil` when the text is empty after trimming whitespace.
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
