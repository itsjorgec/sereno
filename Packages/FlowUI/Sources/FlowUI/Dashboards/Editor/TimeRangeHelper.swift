// TimeRangeHelper — the panel editor's Time range row under the SQL field (D-119): a Column field with a menu of the
// last preview's columns (timestamp-looking ones first, free text allowed, `recorded_at` when nothing is known) and
// "Use dashboard time range", which inserts `<column> BETWEEN :from AND :to` at the SQL field's caret (at the end
// when the field has had none). The insert is the pure `TimeRangeInsert`; the row is a view over
// `PanelEditorModel`.

import FlowStore
import SwiftUI

/// The pure rules of the Time range row (D-119).
public enum TimeRangeInsert {
    /// The column offered when no preview has run or none of its columns looks like a timestamp.
    public static let fallbackColumn = "recorded_at"
    /// The help line under the row.
    public static let help =
        "`:from` and `:to` follow the picker; `:bucket_seconds` groups line charts (see DESIGN §14)."

    /// The menu's columns: date-time columns and names ending in `_at` first, then the rest, each group in result
    /// order.
    public static func columnChoices(_ columns: [QueryResult.Column]) -> [String] {
        let (stamps, others) = columns.reduce(into: ([String](), [String]())) { groups, column in
            if looksLikeTimestamp(column) {
                groups.0.append(column.name)
            } else {
                groups.1.append(column.name)
            }
        }
        return stamps + others
    }

    /// The column the button uses when the field is blank: the first timestamp-looking column, else
    /// ``fallbackColumn``.
    public static func defaultColumn(_ columns: [QueryResult.Column]) -> String {
        columns.first(where: looksLikeTimestamp)?.name ?? fallbackColumn
    }

    static func looksLikeTimestamp(_ column: QueryResult.Column) -> Bool {
        column.type == .datetime || column.name.lowercased().hasSuffix("_at")
    }

    /// `<column> BETWEEN :from AND :to`; a name that is not a plain identifier is double-quoted.
    public static func clause(column: String) -> String {
        let name = column.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = name.first.map { $0.isLetter || $0 == "_" } == true
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
        let quoted = plain ? name : "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        return "\(quoted) BETWEEN :from AND :to"
    }

    /// The button is off once the SQL names `:from`.
    public static func canInsert(into sql: String) -> Bool {
        !sql.contains(":from")
    }

    /// `sql` with the clause inserted at `caret` (a UTF-16 offset, clamped; `nil` = the end), with a space added
    /// where it would touch a neighbouring character, and the caret after the inserted text.
    public static func insert(column: String, into sql: String, at caret: Int?) -> (sql: String, caret: Int) {
        let text = sql as NSString
        let offset = min(max(caret ?? text.length, 0), text.length)
        let before = offset > 0 ? text.substring(with: NSRange(location: offset - 1, length: 1)) : ""
        let after = offset < text.length ? text.substring(with: NSRange(location: offset, length: 1)) : ""
        let lead = before.isEmpty || before.first?.isWhitespace == true ? "" : " "
        let trail = after.isEmpty || after.first?.isWhitespace == true ? "" : " "
        let inserted = lead + clause(column: column) + trail
        let result = text.replacingCharacters(in: NSRange(location: offset, length: 0), with: inserted)
        return (result, offset + (lead + clause(column: column)).utf16.count)
    }
}

/// The Time range row and its help line (D-119), under the SQL field.
struct TimeRangeHelperRow: View {
    let model: PanelEditorModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            LabeledRow("Time range") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    RoundedTextField(
                        model.defaultTimeRangeColumn,
                        text: Binding(get: { model.timeRangeColumn }, set: { model.timeRangeColumn = $0 }),
                        monospaced: true
                    )
                    .accessibilityLabel("Column")
                    columnMenu
                    SecondaryButton("Use dashboard time range", density: .dense) { model.insertTimeRange() }
                        .disabled(!model.canInsertTimeRange)
                        .help("Inserts \(TimeRangeInsert.clause(column: model.effectiveTimeRangeColumn))")
                }
            }
            Text(LocalizedStringKey(TimeRangeInsert.help))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var columnMenu: some View {
        Menu {
            let choices = model.timeRangeColumnChoices
            if choices.isEmpty {
                Text("Run the query to list its columns")
            }
            ForEach(choices, id: \.self) { name in
                Button(name) { model.timeRangeColumn = name }
            }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: DesignTokens.Spacing.sp6, height: DesignTokens.Spacing.sp6)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Columns of the last preview")
        .accessibilityLabel("Choose a column")
    }
}
