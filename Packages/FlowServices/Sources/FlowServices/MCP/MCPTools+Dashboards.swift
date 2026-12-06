// MCPTools+Dashboards — `list_dashboards`, `get_dashboard`, `validate_dashboard` and `create_or_update_dashboard`
// (ADR 0044 §1 to §4). A dashboard saved here is created with a fresh id, and an existing one is replaced only when an
// assistant created it over MCP and nobody saved it in the app since (`DashboardRepository.saveFromAssistant`, one
// transaction). Panel SQL is checked by the paste path's validator and then dry-run through the real, read-only panel
// query path. Nothing here deletes a dashboard.

import FlowEngine
import FlowFormat
import FlowStore
import Foundation

extension MCPTools {
    static func listDashboards(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "list_dashboards",
            title: "List dashboards",
            description: """
            The dashboards the Dashboards list shows for one home (home; default the home selected in the app): \
            that home's and the All-homes ones, by name. Each has slug (unique across every home), name, \
            description, panel_count, home ({ id, name }, or null for All homes), home_scope ("home" or "all"), \
            updated_at and replaceable (true only for a dashboard an assistant created over MCP that nobody has \
            saved in the app since: the only ones create_or_update_dashboard may replace).
            """,
            inputSchema: MCPTool.schema(["home": MCPTool.homeProperty]),
            handler: { arguments throws(MCPToolFailure) in
                let scope = try await source.homeScope(arguments.string("home"))
                let runtime = try source.require()
                let summaries: [DashboardSummary]
                do {
                    summaries = try await runtime.dashboards(home: scope.id)
                } catch {
                    throw MCPToolFailure("Could not read the dashboards: \(error)")
                }
                let entries: [JSONValue] = summaries.map { summary in
                    [
                        "slug": .string(summary.slug.rawValue), "name": .string(summary.name),
                        "description": .optional(summary.description),
                        "panel_count": .number(Double(summary.panelCount)),
                        "home": scope.json(summary.homeID),
                        "home_scope": .string(summary.homeID == nil ? "all" : "home"),
                        "updated_at": MCPTime.string(summary.updatedAt),
                        "replaceable": .bool(summary.isAssistantDraft),
                    ]
                }
                return ["dashboards": .array(entries), "home": scope.json]
            }
        )
    }

    static func getDashboard(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "get_dashboard",
            title: "Get a dashboard",
            description: """
            One dashboard as a sereno.dashboard document, made as File › Export… makes it (secret-looking values \
            masked; home_scope says "home" or "all", never which home), plus home ({ id, name } or null) and \
            replaceable (see list_dashboards). Pass its slug; with home, a dashboard bound to another home is not \
            found.
            """,
            inputSchema: MCPTool.schema([
                "slug": MCPTool.property("string", "The dashboard's slug (unique across every home)."),
                "home": MCPTool.homeProperty,
            ], required: ["slug"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let rawSlug = try arguments.string("slug") else { throw MCPToolFailure("slug is required.") }
                let homeArgument = try arguments.string("home")
                let scope = try await source.homeScope(homeArgument)
                let runtime = try source.require()
                let notFound = MCPToolFailure("No dashboard with slug \"\(rawSlug)\" in this home.")
                guard let slug = Slug(rawValue: rawSlug) else { throw notFound }
                do {
                    guard let dashboard = try await runtime.loadDashboard(slug: slug),
                          homeArgument == nil || dashboard.homeID == nil || scope.contains(dashboard.homeID)
                    else { throw notFound }
                    let now = await runtime.clock.now
                    let document = SecretRedactor().redact(DashboardDocument.make(
                        dashboard: dashboard, appVersion: MCPDocs.currentAppVersion, exportedAt: now
                    ))
                    let replaceable = try await runtime.isAssistantDraft(dashboard: slug)
                    return try [
                        "document": dashboardDocumentJSON(document),
                        "home": scope.json(dashboard.homeID),
                        "replaceable": .bool(replaceable),
                    ]
                } catch let failure as MCPToolFailure {
                    throw failure
                } catch {
                    throw MCPToolFailure("Could not export the dashboard: \(error)")
                }
            }
        )
    }

    static func validateDashboard(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "validate_dashboard",
            title: "Validate a dashboard",
            description: """
            The app's own findings for a sereno.dashboard document, saving nothing: ok (no error), issues \
            (severity, path, message) and notice. First the paste checks (envelope, keys, slug, visualizations, \
            frames and overlaps, time_range, home_scope, SQL that is not one SELECT or WITH, tables outside user_* \
            and the builtin_* views, parameters other than :from, :to, :bucket_seconds and :home; at most 100 \
            panels); then, when those pass, every panel's SQL is dry-run through the real read-only panel query \
            path (1 row, 2 s, the last 24 hours, the home it would be saved into): a refused or failing statement \
            is an error, a timeout a warning. No rows are returned.
            """,
            inputSchema: MCPTool.schema([
                "document": MCPTool.property("object", "A sereno.dashboard document."),
                "home": MCPTool.homeProperty,
            ], required: ["document"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let document = try arguments.object("document") else {
                    throw MCPToolFailure("document is required.")
                }
                let scope = try await source.homeScope(arguments.string("home"))
                let check = try await MCPDashboardCheck.run(document: document, scope: scope, source: source)
                return [
                    "ok": .bool(!check.hasErrors), "issues": .array(check.issues.map(\.json)),
                    "notice": .string(DashboardValidator.sqlGuardNotice), "home": scope.json,
                ]
            }
        )
    }

    static func createOrUpdateDashboard(_ source: MCPRuntimeSource) -> MCPTool {
        MCPTool(
            name: "create_or_update_dashboard",
            title: "Save a dashboard",
            description: """
            Saves a sereno.dashboard document after validate_dashboard's checks (any error saves nothing). Without \
            replace_slug it creates a new dashboard with a fresh id; its slug must be free in every home. With \
            replace_slug it replaces that dashboard, but only one an assistant created over MCP that nobody has \
            saved in the app since (list_dashboards: replaceable); any other is refused and the user must delete or \
            rename it in Sereno. home_scope "home" saves into home (default the home selected in the app), "all" \
            into All homes. Nothing is deleted. Returns slug, name, home, home_scope, panel_count, replaced and \
            warnings.
            """,
            inputSchema: MCPTool.schema([
                "document": MCPTool.property("object", "A sereno.dashboard document."),
                "replace_slug": MCPTool.property(
                    "string", "The slug of a dashboard this server created and nobody changed since, to replace."
                ),
                "home": MCPTool.homeProperty,
            ], required: ["document"]),
            handler: { arguments throws(MCPToolFailure) in
                guard let object = try arguments.object("document") else {
                    throw MCPToolFailure("document is required.")
                }
                let replaceSlug = try arguments.string("replace_slug")
                let scope = try await source.homeScope(arguments.string("home"))
                let check = try await MCPDashboardCheck.run(document: object, scope: scope, source: source)
                guard !check.hasErrors, let document = check.document else { throw dashboardErrors(check) }
                return try await saveDashboard(
                    document,
                    check: check,
                    replaceSlug: replaceSlug,
                    scope: scope,
                    source: source
                )
            }
        )
    }

    private static func saveDashboard(
        _ document: DashboardDocument,
        check: MCPDashboardCheck,
        replaceSlug: String?,
        scope: MCPHomeScope,
        source: MCPRuntimeSource
    ) async throws(MCPToolFailure) -> JSONValue {
        let runtime = try source.require()
        var dashboard = document.dashboard(selectedHome: scope.id)
        var replacing: Slug?
        if let replaceSlug {
            guard let slug = Slug(rawValue: replaceSlug) else {
                throw MCPToolFailure("No dashboard with slug \"\(replaceSlug)\" to replace.")
            }
            replacing = slug
        } else {
            // A fresh id on every create: a document's `dashboard.id` is never a key (ADR 0044 §4).
            dashboard.id = UUID()
        }
        let saved: Dashboard
        do {
            saved = try await runtime.saveDashboardFromAssistant(dashboard, replacing: replacing)
        } catch let error as AssistantDashboardSaveError {
            switch error {
            case let .notFound(slug):
                throw MCPToolFailure("No dashboard with slug \"\(slug)\" to replace.")
            case let .notAssistantDraft(slug):
                throw MCPToolFailure(notReplaceableMessage(slug))
            case .idTaken:
                throw MCPToolFailure("Could not save the dashboard: \(error)")
            }
        } catch let DashboardRepositoryError.slugTaken(slug) {
            throw await slugTakenFailure(slug, replaceSlug: replaceSlug, runtime: runtime)
        } catch {
            throw MCPToolFailure("Could not save the dashboard: \(error)")
        }
        let warnings = check.issues.filter { $0.severity == "warning" }.map { JSONValue.string($0.message) }
        return [
            "slug": .string(saved.slug.rawValue), "name": .string(saved.name), "home": scope.json(saved.homeID),
            "home_scope": .string(saved.homeID == nil ? "all" : "home"),
            "panel_count": .number(Double(saved.panels.count)), "replaced": .bool(replacing != nil),
            "warnings": .array(warnings),
        ]
    }

    /// The refusal for a save whose slug another dashboard has: a rename onto a taken slug, an assistant draft the
    /// call did not name in `replace_slug`, or the user's dashboard.
    private static func slugTakenFailure(
        _ slug: String, replaceSlug: String?, runtime: AppRuntime
    ) async -> MCPToolFailure {
        if let replaceSlug, replaceSlug != slug {
            return MCPToolFailure(
                "Another dashboard has the slug \"\(slug)\"; keep the slug \"\(replaceSlug)\" or choose a free "
                    + "one. Nothing was saved."
            )
        }
        var draft = false
        if let stored = Slug(rawValue: slug) {
            draft = await (try? runtime.isAssistantDraft(dashboard: stored)) ?? false
        }
        if replaceSlug == nil, draft {
            return MCPToolFailure(
                "A dashboard with the slug \"\(slug)\" exists (an assistant created it); pass replace_slug "
                    + "\"\(slug)\" to replace it, or change the slug."
            )
        }
        return MCPToolFailure(notReplaceableMessage(slug))
    }

    /// The refusal for a dashboard the assistant may not replace (ADR 0044 §4).
    static func notReplaceableMessage(_ slug: String) -> String {
        "The dashboard \"\(slug)\" was not created by an assistant, or was changed in the app since; ask the user "
            + "to delete or rename it in Sereno, or save under another slug. Nothing was saved."
    }

    /// The refusal for a check with errors: every error as a line, and as `issues` in the details.
    private static func dashboardErrors(_ check: MCPDashboardCheck) -> MCPToolFailure {
        let errors = check.issues.filter { $0.severity == "error" }
        let lines = errors.map { "- \($0.path): \($0.message)" }
        return MCPToolFailure(
            "The document has errors; nothing was saved:\n" + lines.joined(separator: "\n"),
            details: ["issues": .array(errors.map(\.json))]
        )
    }

    /// The document as JSON, the same bytes File › Export… writes.
    static func dashboardDocumentJSON(_ document: DashboardDocument) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: DashboardDocument.encode(document))
    }
}

/// `validate_dashboard`'s findings, shared with `create_or_update_dashboard` (ADR 0044 §3).
struct MCPDashboardCheck: Sendable {
    /// The most panels a dashboard may have over MCP (ADR 0044 §3, owner question 4).
    static let maxPanels = 100
    /// The dry run's deadline per panel.
    static let dryRunDeadline: Duration = .seconds(2)

    /// The decoded document, `nil` when it does not decode.
    var document: DashboardDocument?
    var issues: [MCPFlowCheck.Issue] = []

    var hasErrors: Bool {
        issues.contains { $0.severity == "error" }
    }

    /// The paste checks, the panel cap, then (when nothing failed) the dry run of every panel's SQL.
    static func run(
        document object: [String: JSONValue], scope: MCPHomeScope, source: MCPRuntimeSource
    ) async throws(MCPToolFailure) -> MCPDashboardCheck {
        var check = MCPDashboardCheck(object: object)
        guard !check.hasErrors, let document = check.document else { return check }
        let runtime = try source.require()
        guard let tables = await runtime.userTables else { throw MCPRuntimeSource.notRunning }
        let home = document.dashboard(selectedHome: scope.id).homeID
        await check.dryRun(document.dashboard.panels, tables: tables, home: home, now: runtime.clock.now)
        return check
    }

    /// The paste path's validator and the panel cap, over the raw object.
    init(object: [String: JSONValue]) {
        let data: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            data = try encoder.encode(JSONValue.object(object))
        } catch {
            issues = [.init(severity: "error", path: "document", message: String(describing: error))]
            return
        }
        let validation = DashboardValidator.validate(data: data)
        let rawPanels = object["dashboard"]?["panels"]?.arrayValue ?? []
        let indexByID = Dictionary(
            rawPanels.enumerated().compactMap { index, panel in
                panel["id"]?.stringValue.flatMap(UUID.init(uuidString:)).map { ($0, index) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        issues = validation.issues.map { issue in
            let path = issue.panelID.flatMap { indexByID[$0] }.map { "dashboard.panels[\($0)]" } ?? "document"
            return .init(severity: issue.severity.rawValue, path: path, message: issue.message)
        }
        if rawPanels.count > Self.maxPanels {
            issues.append(.init(
                severity: "error", path: "dashboard.panels",
                message: "too_many_panels: \(rawPanels.count) panels; a dashboard saved over MCP has at most "
                    + "\(Self.maxPanels)."
            ))
        }
        document = validation.document
    }

    /// Runs every panel's SQL once through `UserTables.query(sql:parameters:limit:deadline:)`, the read-only path a
    /// panel refresh takes, and keeps only the outcome.
    mutating func dryRun(_ panels: [Panel], tables: UserTables, home: HomeID?, now: Date) async {
        let parameters = PanelQueryParameters(
            from: now.addingTimeInterval(-86400),
            to: now,
            bucketSeconds: 3600,
            home: home
        )
        for (index, panel) in panels.enumerated() {
            let path = "dashboard.panels[\(index)]"
            let trimmed = panel.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = trimmed.isEmpty ? "Panel \(index + 1)" : "Panel \"\(trimmed)\""
            do {
                _ = try await tables.query(
                    sql: panel.sql, parameters: parameters, limit: 1, deadline: Self.dryRunDeadline
                )
            } catch let error as QueryError {
                if case .timedOut = error.kind {
                    issues.append(.init(
                        severity: "warning", path: path,
                        message: "\(label): the query took longer than 2 s on a dry run; the panel may time out."
                    ))
                } else {
                    issues.append(.init(severity: "error", path: path, message: "\(label): \(error.description)"))
                }
            } catch {
                issues.append(.init(severity: "error", path: path, message: "\(label): \(error)"))
            }
        }
    }
}
