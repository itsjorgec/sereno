// Dashboard+Validation — pure value checks of a dashboard (ADR 0031 §1, §2; D-64).

import Foundation

/// A problem found in a dashboard value. Every finding is an error: a dashboard with issues is not
/// saved or imported (ADR 0031 §2).
public struct DashboardIssue: Sendable, Hashable {
    /// A stable machine-readable code.
    public enum Code: String, CaseIterable, Sendable, Hashable {
        /// The dashboard name is blank.
        case emptyName = "empty_name"
        /// `grid.columns` is below the minimum panel width, so no panel could fit.
        case invalidColumns = "invalid_columns"
        /// Two panels share one id.
        case duplicatePanelID = "duplicate_panel_id"
        /// A frame breaks `0 ≤ x`, `0 ≤ y`, `x + w ≤ columns`, `w ≥ 1` or `h ≥ 1` (ADR 0031 §1).
        case frameOutOfBounds = "frame_out_of_bounds"
        /// A frame is in bounds but smaller than 2×2 (D-64).
        case frameTooSmall = "frame_too_small"
        /// Two panels share at least one cell.
        case overlap
        /// `refresh_seconds` is below 5 (ADR 0031 §1, §7).
        case refreshTooShort = "refresh_too_short"
        /// The SQL is blank, or only comments.
        case emptySQL = "empty_sql"
        /// The SQL does not start with `SELECT` or `WITH` (ADR 0031 §2).
        case notReadQuery = "not_read_query"
    }

    /// The machine-readable code.
    public var code: Code
    /// A human-readable English message; it names panels by title or id, never by SQL text.
    public var message: String
    /// The panel the finding is about, when there is one.
    public var panel: Panel.ID?
    /// For ``Code/overlap``, the earlier panel of the pair.
    public var otherPanel: Panel.ID?

    /// Creates an issue.
    public init(code: Code, message: String, panel: Panel.ID? = nil, otherPanel: Panel.ID? = nil) {
        self.code = code
        self.message = message
        self.panel = panel
        self.otherPanel = otherPanel
    }
}

public extension Dashboard {
    /// The value checks of ADR 0031 §2, in a stable order: the dashboard, then each panel in array order
    /// (id, frame, refresh, SQL), then overlapping pairs in array order.
    ///
    /// The slug grammar is enforced by ``Slug`` itself (decoding throws), and an unknown visualization
    /// fails to decode (``Visualization``), so neither can reach this value; FlowFormat's
    /// `DashboardValidator` reports both from the raw document. The SQL check is only a shape check:
    /// the real read-only guard (`Statement.isReadonly`, the table allowlist) runs in FlowStore at query
    /// time (`UserTables.query`, ADR 0031 §3).
    func validationIssues() -> [DashboardIssue] {
        var issues: [DashboardIssue] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(DashboardIssue(code: .emptyName, message: "The dashboard needs a name."))
        }
        let columns = grid.columns
        if columns < GridLayout.minimumWidth {
            issues.append(DashboardIssue(
                code: .invalidColumns,
                message: "The grid has \(columns) columns; it needs at least \(GridLayout.minimumWidth)."
            ))
        }
        var seen: Set<Panel.ID> = []
        for panel in panels {
            if !seen.insert(panel.id).inserted {
                issues.append(DashboardIssue(
                    code: .duplicatePanelID,
                    message: "\(panel.label) has the same id as an earlier panel.",
                    panel: panel.id
                ))
            }
            issues += panel.issues(columns: columns)
        }
        for (offset, panel) in panels.enumerated() {
            for earlier in panels[..<offset] where earlier.frame.intersects(panel.frame) {
                issues.append(DashboardIssue(
                    code: .overlap,
                    message: "\(panel.label) overlaps \(earlier.label).",
                    panel: panel.id, otherPanel: earlier.id
                ))
            }
        }
        return issues
    }
}

public extension Panel {
    /// The panel's own findings: frame, refresh interval and SQL shape (see
    /// ``Dashboard/validationIssues()``).
    func issues(columns: Int) -> [DashboardIssue] {
        var issues: [DashboardIssue] = []
        if frame.x < 0 || frame.y < 0 || frame.width < 1 || frame.height < 1 || frame.maxX > columns {
            issues.append(DashboardIssue(
                code: .frameOutOfBounds,
                message: "\(label) at \(frame) does not fit a \(columns)-column grid.",
                panel: id
            ))
        } else if frame.width < GridLayout.minimumWidth || frame.height < GridLayout.minimumHeight {
            issues.append(DashboardIssue(
                code: .frameTooSmall,
                message: "\(label) is \(frame.width)×\(frame.height); panels are at least "
                    + "\(GridLayout.minimumWidth)×\(GridLayout.minimumHeight).",
                panel: id
            ))
        }
        if let refreshSeconds, refreshSeconds < Panel.minimumRefreshSeconds {
            issues.append(DashboardIssue(
                code: .refreshTooShort,
                message: "\(label) refreshes every \(refreshSeconds) s; the minimum is "
                    + "\(Panel.minimumRefreshSeconds) s.",
                panel: id
            ))
        }
        switch Panel.leadingKeyword(of: sql) {
        case nil:
            issues.append(DashboardIssue(code: .emptySQL, message: "\(label) has no query.", panel: id))
        case "select", "with":
            break
        default:
            issues.append(DashboardIssue(
                code: .notReadQuery,
                message: "\(label) must start with SELECT or WITH.",
                panel: id
            ))
        }
        return issues
    }

    /// The first word of `sql`, lowercased, after whitespace, `-- line` and `/* block */` comments; the
    /// first character when it is not a word character (`(`); `nil` when there is nothing (blank, only
    /// comments, or an unterminated block comment).
    static func leadingKeyword(of sql: String) -> String? {
        let scalars = Array(sql.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let next = index + 1 < scalars.count ? scalars[index + 1] : nil
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                index += 1
            } else if scalar == "-", next == "-" {
                while index < scalars.count, scalars[index] != "\n" {
                    index += 1
                }
            } else if scalar == "/", next == "*" {
                index += 2
                while index < scalars.count, !(scalars[index] == "*" && index + 1 < scalars.count
                    && scalars[index + 1] == "/")
                {
                    index += 1
                }
                guard index < scalars.count else { return nil }
                index += 2
            } else {
                break
            }
        }
        var word = String.UnicodeScalarView()
        while index < scalars.count, isWordScalar(scalars[index]) {
            word.append(scalars[index])
            index += 1
        }
        if word.isEmpty {
            return index < scalars.count ? String(scalars[index]) : nil
        }
        return String(word).lowercased()
    }

    /// Whether `sql` has the shape ADR 0031 §2 allows: a leading `SELECT` or `WITH`.
    static func isReadQueryShaped(_ sql: String) -> Bool {
        ["select", "with"].contains(leadingKeyword(of: sql))
    }

    /// The title, or "Untitled panel" when blank (D-65), quoted for messages.
    internal var label: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled panel" : "Panel \"\(trimmed)\""
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9", "_": true
        default: false
        }
    }
}
