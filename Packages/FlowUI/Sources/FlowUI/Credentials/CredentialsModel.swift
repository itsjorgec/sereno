// CredentialsModel — state behind the Credentials view (DESIGN §10, PRD §5.5, ADR 0019).
//
// Secret values never enter this model's state: `create` and `replaceSecret` take the value as an argument,
// hand it to the `SecretStore` and drop it. Rows carry names and metadata only. Failures surface as fixed
// messages (never the underlying error text) and are logged by type only.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation
import os

/// One line of the Credentials table: a name with its metadata and usage. Never a secret.
public struct CredentialItem: Identifiable, Sendable, Hashable {
    public var name: String
    public var kind: CredentialKind
    public var createdAt: Date?
    public var lastUsedAt: Date?
    public var note: String?
    /// `false` for a secret with no metadata row (shown as Custom; it gets a row on first edit).
    public var hasMetadata: Bool
    /// Where Flows reference the credential, sorted by Flow then action.
    public var uses: [CredentialUse]

    public var id: String {
        name
    }

    public var useCount: Int {
        uses.count
    }
}

/// Why a name cannot be used for a new credential.
public enum CredentialNameIssue: Sendable, Hashable {
    case invalid
    case taken
}

/// The result of asking to delete a credential.
public enum CredentialDeleteOutcome: Sendable, Hashable {
    case deleted
    /// Refused: these actions still reference it.
    case blocked([CredentialUse])
    /// The owner did not confirm with Touch ID (ADR 0038 §2 rule 4): nothing was deleted.
    case cancelled
    case failed
}

/// Fixed, secret-free copy for failures.
public enum CredentialsMessages {
    public static let loadFailed = "Could not load credentials."
    public static let saveFailed = "Could not save the credential."
    public static let deleteFailed = "Could not delete the credential."
    public static let unavailable = "The credential store is not available."
}

@MainActor
@Observable
public final class CredentialsModel {
    static let logger = Logger(subsystem: "sereno.ui", category: "credentials")

    public private(set) var items: [CredentialItem] = []
    public private(set) var isLoaded = false
    /// A one-line, secret-free error for the view to show; cleared by the next successful operation.
    public private(set) var errorMessage: String?
    public var search = ""
    /// The Filter chips (D-103), ANDed with the search; kept like the search, not persisted.
    public var filters: [RowFilter] = []
    /// The table's sort (D-102); the header's chevron follows it. Name ascending until the user clicks a header.
    public var sort = CredentialSort()
    /// The selected row's credential name.
    public var selectedName: String?
    /// The credential whose "Referenced by" popover is open (a click on the count, or the row menu's Reveal usage).
    /// Kept here, not in a view, so the one usage cell that shows it reads it in its own body (`SectionGrid` rows are
    /// skipped while their row value is unchanged).
    public var usagePopoverName: String?
    /// Column widths the user dragged in the table, by column id; kept while the window lives.
    public var columnWidths: [String: CGFloat] = [:]
    /// One of the section's sheets (add, edit, replace secret, delete) is up; the view sets it. Back and Forward
    /// stand down while it is (D-101).
    public internal(set) var isPresentingSheet = false
    /// The table's open header menu (D-106); `CredentialsContentView` hosts it, the header buttons and chips use it.
    @ObservationIgnored let headerMenus = TableHeaderMenuCenter()

    @ObservationIgnored private let secretStore: any SecretStore
    @ObservationIgnored private let repository: CredentialRepository
    @ObservationIgnored private let flowSource: (@MainActor () -> [Flow])?
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let confirmSensitive: (@MainActor (String) async -> Bool)?

    /// - Parameters:
    ///   - flowSource: the Flows to scan for usage (the app passes its in-memory list, which includes unsaved
    ///     edits); `nil` scans the stored Flows through the repository.
    ///   - confirmSensitive: asks for Touch ID before a delete (`AppModel.sensitiveConfirmer`, ADR 0038 §2 rule 4);
    ///     `nil` deletes after the D-105 sheet alone.
    public init(
        secretStore: any SecretStore,
        repository: CredentialRepository,
        flowSource: (@MainActor () -> [Flow])? = nil,
        confirmSensitive: (@MainActor (String) async -> Bool)? = nil,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.secretStore = secretStore
        self.repository = repository
        self.flowSource = flowSource
        self.confirmSensitive = confirmSensitive
        self.now = now
    }

    // MARK: - Derived

    /// Every credential name, sorted, for pickers (the inspector's credential field).
    public var names: [String] {
        items.map(\.name)
    }

    /// The table rows after the search and the Filter chips, in the table's sort.
    public var visibleItems: [CredentialItem] {
        CredentialTableListing.sorted(
            CredentialTableListing.filtered(
                CredentialTableListing.searched(items, for: search), by: filters, now: now()
            ),
            by: sort
        )
    }

    // MARK: - Header menus (D-106)

    /// A header menu's (or the Filter editor's) value list: names, kinds, dates and use counts of the credentials the
    /// search leaves, under the query's other filters. Never a secret (ADR 0019): no column holds one.
    func headerValues(_ query: TableValueQuery) async -> TableValueList {
        await CredentialTableListing.values(
            CredentialTableListing.searched(items, for: search), query: query, now: now()
        )
    }

    /// A header menu's Apply: `replacements` replace every filter on `column` (the chips show the result).
    func replaceFilters(on column: String, with replacements: [RowFilter]) {
        filters = SectionTableHeaderMenu.replacing(filters, on: column, with: replacements)
    }

    /// Whether a search or a filter narrows the table (the count reads "M of N").
    public var isNarrowed: Bool {
        SectionCount.isSearching(search) || !filters.isEmpty
    }

    public func item(named name: String) -> CredentialItem? {
        items.first { $0.name == name }
    }

    public func uses(of name: String) -> [CredentialUse] {
        item(named: name)?.uses ?? []
    }

    /// `nil` when `name` can be used for a new credential.
    public func nameIssue(for name: String) -> CredentialNameIssue? {
        Self.nameIssue(for: name, existing: names)
    }

    /// Credential names follow the slug grammar `^[a-z][a-z0-9_]*$` (DESIGN §10, §8).
    nonisolated static func nameIssue(for name: String, existing: [String]) -> CredentialNameIssue? {
        guard Slug.isValid(name) else { return .invalid }
        return existing.contains(name) ? .taken : nil
    }

    // MARK: - Loading

    /// Reloads metadata, secret names and usage. A secret without a row shows as Custom.
    public func refresh() async {
        do {
            let rows = try await repository.all()
            let secretNames = try await secretStore.names()
            let flows = flowSource?()
            let byName = Dictionary(rows.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            var built: [CredentialItem] = []
            for name in Set(byName.keys).union(secretNames).sorted() {
                let row = byName[name]
                let uses: [CredentialUse] = if let flows {
                    CredentialRepository.references(to: name, in: flows)
                } else {
                    try await repository.references(to: name)
                }
                built.append(CredentialItem(
                    name: name, kind: row?.kind ?? .custom, createdAt: row?.createdAt,
                    lastUsedAt: row?.lastUsedAt, note: row?.note, hasMetadata: row != nil,
                    uses: uses.sorted { ($0.flowSlug, $0.actionSlug) < ($1.flowSlug, $1.actionSlug) }
                ))
            }
            items = built
            errorMessage = nil
            isLoaded = true
        } catch {
            fail(CredentialsMessages.loadFailed, error)
        }
    }

    // MARK: - Changes

    /// Stores `value` under `name`, then writes the metadata row. Returns `false` (and sets `errorMessage`)
    /// when the name is unusable or either write fails. `value` is not retained.
    @discardableResult
    public func create(name: String, kind: CredentialKind, secret value: String, note: String?) async -> Bool {
        guard nameIssue(for: name) == nil, !value.isEmpty else { return false }
        do {
            try await secretStore.setSecret(value, named: name)
            let record = CredentialRecord(name: name, kind: kind, createdAt: now(), note: Self.clean(note))
            try await repository.upsert(record)
        } catch {
            // The secret may have been stored before the row failed: reload, but keep the message.
            await refresh()
            fail(CredentialsMessages.saveFailed, error)
            return false
        }
        await refresh()
        return true
    }

    /// Changes the kind and note; a secret with no row gets one now.
    @discardableResult
    public func update(name: String, kind: CredentialKind, note: String?) async -> Bool {
        do {
            var record = try await repository.credential(named: name)
                ?? CredentialRecord(name: name, kind: .custom)
            record.kind = kind
            record.note = Self.clean(note)
            try await repository.upsert(record)
        } catch {
            fail(CredentialsMessages.saveFailed, error)
            return false
        }
        await refresh()
        return true
    }

    /// Replaces the stored secret. Metadata (including `createdAt`) is untouched.
    @discardableResult
    public func replaceSecret(name: String, with value: String) async -> Bool {
        guard !value.isEmpty, item(named: name) != nil else { return false }
        do {
            try await secretStore.setSecret(value, named: name)
        } catch {
            fail(CredentialsMessages.saveFailed, error)
            return false
        }
        errorMessage = nil
        return true
    }

    /// Deletes the secret and its row, unless a Flow still references the credential. After the uses check it asks
    /// for Touch ID (ADR 0038 §2 rule 4); a refusal is `.cancelled` and the credential stays.
    public func delete(name: String) async -> CredentialDeleteOutcome {
        await refresh()
        let uses = uses(of: name)
        guard uses.isEmpty else { return .blocked(uses) }
        if let confirmSensitive, await !confirmSensitive(SensitiveReason.deleteCredential(name)) {
            return .cancelled
        }
        do {
            try await secretStore.deleteSecret(named: name)
            try await repository.delete(named: name)
        } catch {
            fail(CredentialsMessages.deleteFailed, error)
            return .failed
        }
        await refresh()
        return .deleted
    }

    public func clearError() {
        errorMessage = nil
    }

    // MARK: - Helpers

    private static func clean(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func fail(_ message: String, _ error: any Error) {
        Self.logger.error("\(message, privacy: .public) (\(String(describing: type(of: error)), privacy: .public))")
        errorMessage = message
    }
}

/// Formatting for the table's date columns.
public enum CredentialsFormat {
    /// "never", "just now", "5 min ago", "3 h ago", "yesterday", "4 d ago", then a short date.
    public static func relative(_ date: Date?, now: Date) -> String {
        guard let date else { return "never" }
        let seconds = now.timeIntervalSince(date)
        guard seconds >= 60 else { return "just now" }
        let minutes = Int(seconds / 60)
        if minutes < 60 {
            return "\(minutes) min ago"
        }
        let hours = minutes / 60
        if hours < 24 {
            return "\(hours) h ago"
        }
        let days = hours / 24
        if days == 1 {
            return "yesterday"
        }
        if days < 14 {
            return "\(days) d ago"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    public static func created(_ date: Date?) -> String {
        date?.formatted(date: .abbreviated, time: .omitted) ?? "—"
    }

    public static func kindLabel(_ kind: CredentialKind) -> String {
        switch kind {
        case .apiKey: "API key"
        case .bearer: "Bearer token"
        case .basic: "Basic auth"
        case .custom: "Custom"
        }
    }

    public static func usageLabel(_ count: Int) -> String {
        count == 1 ? "1 action" : "\(count) actions"
    }
}
