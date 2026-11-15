// DashboardImportPlan — what the import sheet shows for one `sereno.dashboard` document (D-127, ADR 0031 §2): the
// validator's findings (a panel whose SQL names a table outside the allowlist is an error), the tables the panels
// read (from the SQL text, never by running it), the `user_*` tables that do not exist here, and Replace / Import as
// copy when a dashboard with the slug exists. UIKit-free; tested by `swift test`.

import FlowEngine
import FlowFormat
import Foundation

/// What the store holds that a dashboard import is checked against; the app gathers it before the sheet opens.
public struct DashboardImportContext: Sendable, Hashable {
    /// Every stored dashboard's slug (a copy takes the next free one).
    public var slugs: [Slug]
    /// The stored dashboard with the document's slug, when there is one.
    public var existing: Dashboard?
    /// The user tables in this database, by bare name (`humidity` for `user_humidity`).
    public var userTables: Set<String>

    public init(slugs: [Slug] = [], existing: Dashboard? = nil, userTables: Set<String> = []) {
        self.slugs = slugs
        self.existing = existing
        self.userTables = userTables
    }
}

/// The import sheet's state for one dashboard document (D-127).
public struct DashboardImportPlan: Sendable, Hashable {
    public typealias Resolution = FlowImportPlan.Resolution

    /// A stored dashboard with the document's slug, and how the document differs from it.
    public struct Conflict: Sendable, Hashable {
        public var existing: Dashboard
        /// One short line per difference ("Name: Home → Energy", "Panels: 3 → 5"); never empty.
        public var changes: [String]
    }

    /// The decoded file (FlowFormat's `DashboardDocument`; FlowUI's own type of that name is the editor).
    public let document: DashboardExportDocument
    /// Everything `DashboardValidator` found; errors (a refused table among them) block the import.
    public let issues: [DashboardDocumentIssue]
    /// Every table, view or table function the panels' SQL names, sorted.
    public let tables: [String]
    /// The `user_*` tables the panels read that this database does not have, sorted.
    public let missingTables: [String]
    /// Present when a dashboard with the document's slug is stored.
    public let conflict: Conflict?
    /// Only meaningful with a conflict.
    public var resolution: Resolution = .copy
    let takenSlugs: [Slug]

    /// - Throws: ``ImportFileError/unreadableDashboard(_:)`` when the document does not decode (envelope, slug,
    ///   visualization or shape); a decoded document with errors still makes a plan, blocked.
    public init(data: Data, context: DashboardImportContext) throws {
        let validation = DashboardValidator.validate(data: data)
        guard let document = validation.document else {
            let message = validation.errors.first?.message ?? "The dashboard could not be read."
            throw ImportFileError.unreadableDashboard(message)
        }
        self.init(document: document, issues: validation.issues, context: context)
    }

    public init(document: DashboardExportDocument, issues: [DashboardDocumentIssue], context: DashboardImportContext) {
        self.document = document
        self.issues = issues
        let read = Set(document.dashboard.panels.flatMap { DashboardSQL.tablesRead($0.sql) })
        tables = read.sorted()
        missingTables = read.filter { name in
            DashboardSQL.access(name) == .userTable && !context.userTables.contains(String(name.dropFirst(5)))
        }.sorted()
        let existing = context.existing.flatMap { $0.slug == document.dashboard.slug ? $0 : nil }
        conflict = existing
            .map { Conflict(existing: $0, changes: ImportText.changes(from: $0, to: document.dashboard)) }
        takenSlugs = context.slugs
    }

    public var name: String {
        document.dashboard.name
    }

    public var panelCount: Int {
        document.dashboard.panels.count
    }

    public var errors: [DashboardDocumentIssue] {
        issues.filter { $0.severity == .error }
    }

    public var warnings: [DashboardDocumentIssue] {
        issues.filter { $0.severity == .warning }
    }

    /// Any validation error: the sheet lists them and Import stays disabled.
    public var blocked: Bool {
        !errors.isEmpty
    }

    /// Whether Import saves over the stored dashboard with the slug.
    public var isReplacing: Bool {
        conflict != nil && resolution == .replace
    }

    /// The dashboard to save. Replace: the stored dashboard's id and slug. Import as copy: a new id, the next free
    /// slug (`_2`) and new panel ids. No conflict: a new id, the document's slug and panel ids. The time range, the
    /// grid and every panel's frame, SQL and options are the document's.
    /// - Throws: ``ImportFileError/blocked`` while the document has errors.
    public func importedDashboard(makeID: () -> UUID = { UUID() }) throws -> Dashboard {
        guard !blocked else { throw ImportFileError.blocked }
        var dashboard = document.dashboard
        switch (conflict, resolution) {
        case let (conflict?, .replace):
            dashboard.id = conflict.existing.id
        case (.some, .copy):
            dashboard.id = makeID()
            dashboard.slug = dashboard.slug.uniqued(against: takenSlugs)
            for index in dashboard.panels.indices {
                dashboard.panels[index].id = makeID()
            }
        case (nil, _):
            dashboard.id = makeID()
        }
        return dashboard
    }
}
