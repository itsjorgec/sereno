// PanelText — the words a panel card shows (D-65): the footer, the inline states and where an SQL error sits.
// Pure and UIKit-free; tested by swift test.

import FlowEngine
import Foundation

enum PanelText {
    static let untitled = "Untitled panel"
    static let noRows = "No rows"
    static let notRun = "Not run yet"

    /// The card title: the panel's, or "Untitled panel" when it is blank.
    static func title(_ title: String) -> String {
        isBlank(title) ? untitled : title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The title is empty or only whitespace (the header then shows "Untitled panel" in `textSecondary`).
    static func isBlank(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `Updated 12 s ago · 240 rows`; a table cut at `dashboardTableRows` reads `· first 200 of 1,000 rows` (D-120).
    static func footer(updatedAt: Date, now: Date, rowCount: Int, isTable: Bool = false) -> String {
        let rows = isTable ? tableRows(rowCount) : rows(rowCount)
        return "Updated \(age(of: updatedAt, now: now)) · \(rows)"
    }

    /// The rows of a sorted table result that are drawn: the first `dashboardTableRows` (D-120).
    static func drawnRows<Rows: Collection>(_ rows: Rows) -> Rows.SubSequence {
        rows.prefix(DesignTokens.Metrics.dashboardTableRows)
    }

    /// `240 rows` up to the cap, `first 200 of 1,000 rows` past it.
    static func tableRows(_ count: Int) -> String {
        let limit = DesignTokens.Metrics.dashboardTableRows
        guard count > limit else { return rows(count) }
        return "first \(DataFormat.count(limit)) of \(rows(count))"
    }

    /// `Showing 200 of 1,000 rows` for the editor's Rows grid when it is cut; `nil` otherwise (D-120).
    static func showing(_ count: Int) -> String? {
        let limit = DesignTokens.Metrics.dashboardTableRows
        guard count > limit else { return nil }
        return "Showing \(DataFormat.count(limit)) of \(rows(count))"
    }

    /// `just now` under a second, then `12 s ago`, `3 min ago`, `5 h ago`, `2 d ago`.
    static func age(of date: Date, now: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(date)))
        switch seconds {
        case ..<1: return "just now"
        case ..<60: return "\(seconds) s ago"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }

    /// When the footer next changes: every second for the first minute, then on each whole minute of age.
    static func nextTick(after date: Date, updatedAt: Date) -> Date {
        let age = date.timeIntervalSince(updatedAt)
        guard age >= 60 else { return date.addingTimeInterval(1) }
        let minutes = (age / 60).rounded(.down) + 1
        return updatedAt.addingTimeInterval(minutes * 60)
    }

    /// `1 row`, `1,000 rows`.
    static func rows(_ count: Int) -> String {
        "\(DataFormat.count(count)) \(count == 1 ? "row" : "rows")"
    }

    /// `Truncated at 1,000 rows`.
    static func truncated(_ count: Int) -> String {
        "Truncated at \(DataFormat.count(count)) rows"
    }

    /// `Took longer than 2 s`.
    static func timedOut(_ duration: Duration) -> String {
        let seconds = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        return "Took longer than \(PanelData.format(seconds, decimals: nil)) s"
    }

    /// `Line 2, column 5` for SQLite's UTF-8 byte `offset` into `sql`; `nil` when it is past the end.
    static func errorLocation(sql: String, offset: Int) -> String? {
        guard offset >= 0, offset <= sql.utf8.count else { return nil }
        let prefix = sql[..<sql.utf8.index(sql.utf8.startIndex, offsetBy: offset)]
        let lines = prefix.split(separator: "\n", omittingEmptySubsequences: false)
        let column = (lines.last?.count ?? 0) + 1
        return "Line \(lines.count), column \(column)"
    }
}

extension PanelText {
    /// The VoiceOver summary of a visualization; Swift Charts adds its own audio graph on top.
    static func summary(_ content: PanelData.Content) -> String {
        switch content {
        case let .stat(stat):
            return [stat.column, stat.text, stat.unit].compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: " ")
        case let .table(table):
            return "Table, \(rows(table.rows.count)), \(table.columns.count) columns"
        case let .bar(bar):
            let values = bar.points.map(\.value)
            var text = "Bar chart of \(bar.valueColumn)"
            if let category = bar.categoryColumn {
                text += " by \(category)"
            }
            text += ", \(bar.points.count) bars"
            if let low = values.min(), let high = values.max() {
                text += ", from \(PanelData.format(low, decimals: nil)) to \(PanelData.format(high, decimals: nil))"
            }
            return text
        case let .line(line):
            let points = line.series.reduce(0) { $0 + $1.points.count }
            let names = line.series.map(\.name).joined(separator: ", ")
            return "Line chart, \(line.series.count) series (\(names)), \(points) points"
        case let .problem(problem):
            return problem.description
        }
    }
}
