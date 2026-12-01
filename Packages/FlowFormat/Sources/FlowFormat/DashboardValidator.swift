// DashboardValidator — checks a `sereno.dashboard` file before import (ADR 0031 §2, D-127).
//
// `Slug` and `Visualization` throw on decode, so a bad slug or an unknown visualization never becomes a value;
// those are reported here from the raw JSON. The rest is a decoded `Dashboard.validationIssues()` result, plus one
// error per panel whose SQL names a table outside the query guard's allowlist (`DashboardSQL`, read from the text).
import FlowEngine
import Foundation

/// One finding about a dashboard file.
public struct DashboardDocumentIssue: Sendable, Hashable {
    public enum Severity: String, Sendable, Hashable {
        /// Import must not proceed.
        case error
        /// Import may proceed; something was ignored or is unusual.
        case warning
    }

    public enum Code: Hashable, Sendable {
        case malformedJSON
        case wrongFormat
        case unsupportedVersion
        case invalidExportedAt
        case invalidSlug
        case unknownVisualization
        case reservedVisualization
        case unknownKey
        /// `dashboard.time_range` is neither a known preset nor a custom from/to pair (D-119).
        case invalidTimeRange
        /// A panel's SQL names a table the query guard refuses (`runs`, `sqlite_master`, …; `DashboardSQL`, D-127).
        case forbiddenTable
        /// A panel's SQL binds a parameter other than `:from`, `:to`, `:bucket_seconds` and `:home` (ADR 0041 §7).
        case unknownParameter
        /// `home_scope` is neither `"home"` nor `"all"` (format version 2, ADR 0041 §9).
        case invalidHomeScope
        /// A `DashboardIssue` from `Dashboard.validationIssues()`, carried through with its own code.
        case dashboard(DashboardIssue.Code)
    }

    public var severity: Severity
    public var code: Code
    public var message: String
    /// The panel the finding is about, when the file gives a readable id.
    public var panelID: UUID?
    /// The panel's title as written in the file (may be empty).
    public var panelTitle: String?

    public init(
        severity: Severity,
        code: Code,
        message: String,
        panelID: UUID? = nil,
        panelTitle: String? = nil
    ) {
        self.severity = severity
        self.code = code
        self.message = message
        self.panelID = panelID
        self.panelTitle = panelTitle
    }
}

/// The result of ``DashboardValidator/validate(data:)``.
public struct DashboardValidation: Sendable, Hashable {
    public var issues: [DashboardDocumentIssue]
    /// The decoded document, present when the file decoded (it may still carry error-level issues).
    public var document: DashboardDocument?

    public var errors: [DashboardDocumentIssue] {
        issues.filter { $0.severity == .error }
    }

    public var warnings: [DashboardDocumentIssue] {
        issues.filter { $0.severity == .warning }
    }

    /// No error-level issue; warnings do not block import.
    public var isValid: Bool {
        errors.isEmpty
    }

    /// Always shown with the result: the check here is shape-only.
    public var notice: String {
        DashboardValidator.sqlGuardNotice
    }

    public init(issues: [DashboardDocumentIssue] = [], document: DashboardDocument? = nil) {
        self.issues = issues
        self.document = document
    }
}

public enum DashboardValidator {
    /// A panel's SQL passing this validator is not a safety claim.
    public static let sqlGuardNotice =
        "Panel queries are only checked here for a leading SELECT or WITH and for the tables their text names. The "
            + "real SQL guard (table allowlist on the compiled statement, read-only connection, row cap, 2 s "
            + "deadline) runs when a panel queries, in FlowStore."

    static let timeRangeMessage = "time_range must be {\"preset\": \"15m\"} (15m, 30m, 1h, 24h, 7d, 30d, 60d "
        + "or 90d) or {\"from\": …, \"to\": …} with two ISO-8601 timestamps, from before to."

    private static let topKeys: Set = [
        "format", "format_version", "exported_at", "app_version", "home_scope", "dashboard",
    ]
    private static let dashboardKeys: Set = [
        "id", "slug", "name", "description", "grid", "time_range", "panels",
    ]
    private static let panelKeys: Set = [
        "id", "title", "x", "y", "w", "h", "visualization", "sql", "options", "refresh_seconds",
    ]

    public static func validate(data: Data) -> DashboardValidation {
        guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
            return failed(.malformedJSON, "The file is not a JSON object.")
        }
        guard root["format"] as? String == DashboardDocument.formatIdentifier else {
            let found = (root["format"] as? String) ?? "(missing)"
            return failed(
                .wrongFormat,
                "Expected \"format\": \"\(DashboardDocument.formatIdentifier)\", found \"\(found)\"."
            )
        }
        guard let version = root["format_version"] as? Int, (1 ... DashboardDocument.formatVersion).contains(version)
        else {
            let found = root["format_version"].map { "\($0)" } ?? "(missing)"
            return failed(
                .unsupportedVersion,
                "Unsupported dashboard format_version \(found); "
                    + "this build reads versions 1...\(DashboardDocument.formatVersion)."
            )
        }

        var issues: [DashboardDocumentIssue] = []
        issues += unknownKeys(in: root, allowed: topKeys, path: "")
        if let exported = root["exported_at"] as? String, ISO8601DateFormatter().date(from: exported) != nil {
            // Parsed again by the decoder below.
        } else {
            issues.append(.init(
                severity: .error, code: .invalidExportedAt,
                message: "exported_at must be an ISO-8601 date such as 2026-09-30T12:00:00Z."
            ))
        }
        if let scope = root["home_scope"], (scope as? String).flatMap(DashboardDocument.HomeScope.init) == nil {
            issues.append(.init(
                severity: .error, code: .invalidHomeScope,
                message: "home_scope must be \"home\" (one home, chosen when importing) or \"all\" (All homes)."
            ))
        }
        if let dashboard = root["dashboard"] as? [String: Any] {
            issues += rawIssues(dashboard: dashboard)
        }

        guard !issues.contains(where: { $0.severity == .error }) else {
            return DashboardValidation(issues: issues)
        }
        let document: DashboardDocument
        do {
            document = try JSONCoding.decoder.decode(DashboardDocument.self, from: data)
        } catch {
            issues.append(.init(severity: .error, code: .malformedJSON, message: "Malformed dashboard: \(error)"))
            return DashboardValidation(issues: issues)
        }
        if let range = document.dashboard.timeRange, DashboardTimeRange(json: range) == nil {
            issues.append(.init(severity: .error, code: .invalidTimeRange, message: Self.timeRangeMessage))
        }
        let titles = Dictionary(
            document.dashboard.panels.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first }
        )
        for issue in document.dashboard.validationIssues() {
            issues.append(.init(
                severity: .error, code: .dashboard(issue.code), message: issue.message,
                panelID: issue.panel, panelTitle: issue.panel.flatMap { titles[$0] }
            ))
        }
        issues += forbiddenTables(document.dashboard.panels)
        issues += unknownParameters(document.dashboard.panels)
        return DashboardValidation(issues: issues, document: document)
    }

    /// One error per panel whose SQL names a table the guard refuses (D-127).
    static func forbiddenTables(_ panels: [Panel]) -> [DashboardDocumentIssue] {
        panels.compactMap { panel in
            let refused = DashboardSQL.refusedTables(panel.sql)
            guard !refused.isEmpty else { return nil }
            let trimmed = panel.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = trimmed.isEmpty ? "Untitled panel" : "Panel \"\(trimmed)\""
            let names = refused.map { "\"\($0)\"" }.joined(separator: ", ")
            return .init(
                severity: .error, code: .forbiddenTable,
                message: "\(label) reads \(names); \(DashboardSQL.allowlistText).",
                panelID: panel.id, panelTitle: panel.title
            )
        }
    }

    /// One error per panel whose SQL binds a parameter FlowStore refuses (ADR 0041 §7).
    static func unknownParameters(_ panels: [Panel]) -> [DashboardDocumentIssue] {
        panels.compactMap { panel in
            let unknown = DashboardSQL.unknownParameters(panel.sql)
            guard !unknown.isEmpty else { return nil }
            let trimmed = panel.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = trimmed.isEmpty ? "Untitled panel" : "Panel \"\(trimmed)\""
            let names = unknown.map { "\"\($0)\"" }.joined(separator: ", ")
            return .init(
                severity: .error, code: .unknownParameter,
                message: "\(label) uses the parameter \(names); a panel can use :from, :to, :bucket_seconds and :home.",
                panelID: panel.id, panelTitle: panel.title
            )
        }
    }

    // MARK: - Raw JSON checks

    private static func rawIssues(dashboard: [String: Any]) -> [DashboardDocumentIssue] {
        var issues = unknownKeys(in: dashboard, allowed: dashboardKeys, path: "dashboard.")
        if let slug = dashboard["slug"] as? String, !Slug.isValid(slug) {
            issues.append(.init(
                severity: .error, code: .invalidSlug,
                message: "The dashboard slug \"\(slug)\" is not valid; use lowercase letters, digits and "
                    + "underscores, starting with a letter."
            ))
        }
        let panels = dashboard["panels"] as? [[String: Any]] ?? []
        for (index, panel) in panels.enumerated() {
            let title = panel["title"] as? String ?? ""
            let id = (panel["id"] as? String).flatMap { UUID(uuidString: $0) }
            let label = title.isEmpty ? "Panel \(index + 1)" : "Panel \"\(title)\""
            issues += unknownKeys(in: panel, allowed: panelKeys, path: "dashboard.panels[\(index)].")
            guard let raw = panel["visualization"] as? String, Visualization(rawValue: raw) == nil else { continue }
            let known = Visualization.allCases.map(\.rawValue).joined(separator: ", ")
            if Visualization.reserved.contains(raw) {
                issues.append(.init(
                    severity: .error, code: .reservedVisualization,
                    message: "\(label) uses \"\(raw)\", which is not available yet; use one of \(known).",
                    panelID: id, panelTitle: title
                ))
            } else {
                issues.append(.init(
                    severity: .error, code: .unknownVisualization,
                    message: "\(label) uses the unknown visualization \"\(raw)\"; use one of \(known).",
                    panelID: id, panelTitle: title
                ))
            }
        }
        return issues
    }

    private static func unknownKeys(
        in object: [String: Any],
        allowed: Set<String>,
        path: String
    ) -> [DashboardDocumentIssue] {
        object.keys.filter { !allowed.contains($0) }.sorted().map { key in
            .init(
                severity: .warning, code: .unknownKey,
                message: "Unknown key \"\(path)\(key)\" will be ignored."
            )
        }
    }

    private static func failed(_ code: DashboardDocumentIssue.Code, _ message: String) -> DashboardValidation {
        DashboardValidation(issues: [.init(severity: .error, code: code, message: message)])
    }
}
