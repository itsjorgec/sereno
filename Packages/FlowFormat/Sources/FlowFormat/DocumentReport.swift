// DocumentReport — one validation pass over a `sereno.flow` or `sereno.dashboard` document as text lines, the
// library half of the `sereno-validate` command (ADR 0036). Pure: no file access, no process exit; the command
// reads the bytes and prints these lines.
import FlowEngine
import Foundation

/// The outcome of validating raw document bytes: one `severity: path: message` line per finding and the exit
/// status a command-line caller reports (`0` no errors, `1` errors, `2` the bytes are not JSON).
public struct DocumentReport: Sendable, Hashable {
    /// One finding, printed as `severity: path: message`.
    public struct Line: Sendable, Hashable, CustomStringConvertible {
        public enum Severity: String, Sendable, Hashable {
            case error
            case warning
        }

        public var severity: Severity
        /// Where the finding points: `format`, `flow`, `actions.<slug>.<field>`, `edges.<from>-><to>`,
        /// `dashboard.panels["<title>"]`, or `document` when nothing narrower is known.
        public var path: String
        public var message: String

        public init(severity: Severity, path: String, message: String) {
            self.severity = severity
            self.path = path
            self.message = message
        }

        public var description: String {
            "\(severity.rawValue): \(path): \(message)"
        }
    }

    public static let cleanStatus: Int32 = 0
    public static let errorStatus: Int32 = 1
    public static let unreadableStatus: Int32 = 2

    public var lines: [Line]
    /// `cleanStatus`, `errorStatus` or `unreadableStatus`.
    public var status: Int32

    public var errors: [Line] {
        lines.filter { $0.severity == .error }
    }

    public var warnings: [Line] {
        lines.filter { $0.severity == .warning }
    }

    /// Validates `data` as the document its `format` names: `sereno.dashboard` through ``DashboardValidator``,
    /// anything else as a `sereno.flow` through ``FlowFormat/decode(_:)`` and ``FlowValidator`` (so a wrong
    /// `format` is reported by the Flow decoder's message). Bytes that are not a JSON object are
    /// `unreadableStatus`.
    public init(validating data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            lines = [Line(severity: .error, path: "document", message: "The input is not a JSON object.")]
            status = Self.unreadableStatus
            return
        }
        let format = object["format"] as? String
        isDashboard = format == DashboardDocument.formatIdentifier
        isAliases = format == CapabilityAliasesDocument.formatIdentifier
        lines = if isAliases {
            Self.aliasesLines(data)
        } else if isDashboard {
            Self.dashboardLines(data)
        } else {
            Self.flowLines(data)
        }
        status = lines.contains { $0.severity == .error } ? Self.errorStatus : Self.cleanStatus
    }

    /// Whether the input named the dashboard format (the summary line says "the dashboard", not "the Flow").
    public private(set) var isDashboard = false

    /// Whether the input named the capability aliases format (the summary line says "the aliases").
    public private(set) var isAliases = false

    /// The report's text: one line per finding, then a summary line.
    public var text: String {
        var out = lines.map(\.description)
        switch status {
        case Self.unreadableStatus:
            out.append("Could not read the document.")
        case Self.errorStatus:
            let subject = isAliases ? "the aliases" : (isDashboard ? "the dashboard" : "the Flow")
            out.append(Self.summary(errors: errors.count, warnings: warnings.count) + "; \(subject) will not import.")
        default:
            out.append(lines.isEmpty ? "Valid." : Self.summary(errors: 0, warnings: warnings.count) + "; valid.")
        }
        return out.joined(separator: "\n")
    }

    private static func summary(errors: Int, warnings: Int) -> String {
        let errorText = errors == 1 ? "1 error" : "\(errors) errors"
        let warningText = warnings == 1 ? "1 warning" : "\(warnings) warnings"
        return "\(errorText), \(warningText)"
    }

    // MARK: - Flows

    private static func flowLines(_ data: Data) -> [Line] {
        let document: FlowDocument
        do {
            document = try FlowFormat.decode(data)
        } catch let error as FlowFormatError {
            return [Line(severity: .error, path: path(for: error), message: error.description)]
        } catch {
            return [Line(severity: .error, path: "document", message: String(describing: error))]
        }
        var lines: [Line] = []
        do {
            try FlowImporter.checkAppVersion(document)
        } catch {
            lines.append(Line(severity: .error, path: "requires.app_min_version", message: error.description))
        }
        lines += FlowValidator.validate(document).map { issue in
            Line(
                severity: issue.severity == .error ? .error : .warning,
                path: path(for: issue),
                message: issue.message
            )
        }
        return lines
    }

    /// Where a decode failure points: the envelope field, the unknown key's own path, else the whole document.
    private static func path(for error: FlowFormatError) -> String {
        switch error {
        case .wrongFormat: "format"
        case .unsupportedVersion: "format_version"
        case let .unknownKey(path): path
        case .requiresNewerApp: "requires.app_min_version"
        case .invalidDocument, .malformedJSON, .unmappedDevice: "document"
        }
    }

    /// `actions.<slug>.<field>`, `actions.<slug>`, `edges.<from>-><to>` or `flow`.
    static func path(for issue: FlowIssue) -> String {
        if let edge = issue.edge {
            return "edges.\(edge.from.rawValue)->\(edge.to.rawValue)"
        }
        guard let action = issue.action else { return "flow" }
        guard let field = issue.field, !field.isEmpty else { return "actions.\(action.rawValue)" }
        return "actions.\(action.rawValue).\(field)"
    }

    // MARK: - Capability aliases

    private static func aliasesLines(_ data: Data) -> [Line] {
        CapabilityAliasesValidator.validate(data: data).issues.map { issue in
            Line(
                severity: issue.severity == .error ? .error : .warning,
                path: issue.path,
                message: issue.message
            )
        }
    }

    // MARK: - Dashboards

    private static func dashboardLines(_ data: Data) -> [Line] {
        DashboardValidator.validate(data: data).issues.map { issue in
            let path = issue.panelTitle.map { "dashboard.panels[\(JSONValue.string($0).description)]" } ?? "dashboard"
            return Line(
                severity: issue.severity == .error ? .error : .warning,
                path: path,
                message: issue.message
            )
        }
    }
}
