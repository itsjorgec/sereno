// DataQueryBar — query mode (DESIGN §10 "Query mode"; mockup 04 `.qbar`): the monospace SQL editor, Run (⌘↩), the
// inline error or the row count and timing, and the last ten queries. Results fill the same grid.

import FlowStore
import SwiftUI

struct DataQueryBar: View {
    @Bindable var model: DataModel

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            SQLEditor(
                text: $model.queryText,
                autocomplete: model.autocomplete,
                onRun: { Task { await model.runQuery() } },
                onEditingChanged: { model.isEditingText = $0 }
            )
            .frame(height: DataMetrics.queryEditorHeight)
            .background(DesignTokens.Colors.surface, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(model.queryError == nil ? DesignTokens.Colors.border : DesignTokens.Colors.danger)
            )
            .accessibilityLabel("SQL query")
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PrimaryButton("Run", systemImage: "play.fill") { Task { await model.runQuery() } }
                    .disabled(model.isRunningQuery)
                Text("⌘↩ · ⌃Space suggests")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                status
                Spacer(minLength: DesignTokens.Spacing.sp2)
                historyMenu
                Text("Saved queries and dashboards arrive in Phase 2")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.sp3)
        .padding(.top, DesignTokens.Spacing.sp2)
        .padding(.bottom, DesignTokens.Spacing.sp3)
        .background(DesignTokens.Colors.surfaceSunken)
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
    }

    @ViewBuilder
    private var status: some View {
        if let error = model.queryError {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Image(systemName: "exclamationmark.circle.fill")
                    .accessibilityHidden(true)
                Text(DataFormat.queryErrorText(error, sql: model.queryText))
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.danger)
            .accessibilityLabel("Query error: \(error.message)")
        } else if let result = model.queryResult {
            Text(DataFormat.queryStatus(result))
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .monospacedDigit()
        }
    }

    private var historyMenu: some View {
        Menu {
            if model.history.isEmpty {
                Text("No queries yet")
            }
            ForEach(model.history, id: \.self) { sql in
                Button(sql.replacingOccurrences(of: "\n", with: " ")) { model.queryText = sql }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
        }
        .menuStyle(.button)
        .buttonStyle(IconButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Recent queries")
        .accessibilityLabel("Recent queries")
    }
}

/// The autocomplete popover for the SQL editor: the `{{` popover's chrome and rows (DESIGN §8, §10).
struct SQLAutocompleteView: View {
    static let width: CGFloat = ReferenceAutocompleteView.widthRange.lowerBound

    /// The rows area's height: up to ten 28 pt rows plus the list padding, then it scrolls. A fixed height, not a
    /// `maxHeight`: the editor measures the popover with `sizeThatFits`, and a `ScrollView` capped only by
    /// `maxHeight` reports whatever its lazy content has realized, which before the first rows lay out is the
    /// padding alone (2 × sp1 = 8 pt). That collapsed the list to a strip in the panel editor sheet; the `{{`
    /// popover had the same bug and the same fix in slice 6 (`AutocompleteLayout.listHeight`).
    static func listHeight(itemCount: Int) -> CGFloat {
        AutocompleteLayout.listHeight(
            itemCount: itemCount, rowHeight: DesignTokens.Metrics.rowHeight, padding: DesignTokens.Spacing.sp1
        )
    }

    let model: SQLAutocompleteModel
    /// Rows shown before the list scrolls; the editor lowers it when the window has no room for ten
    /// (`SQLAutocompletePlacement`).
    var maxVisibleRows = AutocompleteLayout.maxVisibleRows
    let onAccept: (Int) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.header.uppercased())
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .padding(.top, DesignTokens.Spacing.sp2)
                .padding(.bottom, DesignTokens.Spacing.sp1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                            ReferenceAutocompleteRow(
                                item: item, term: model.context?.term ?? "", isSelected: index == model.selectedIndex,
                                accentSoft: DesignTokens.Colors.accentSoft(for: colorScheme)
                            )
                            .contentShape(Rectangle())
                            .onHover {
                                if $0 {
                                    model.select(index: index)
                                }
                            }
                            .onTapGesture { onAccept(index) }
                        }
                    }
                    .padding(DesignTokens.Spacing.sp1)
                }
                .frame(height: Self.listHeight(itemCount: min(model.items.count, maxVisibleRows)))
                // Scroll by the row's own identity (the ForEach id). A second, positional `.id(index)` made the lazy
                // stack keep stale rows after the list changed (the `{{` popover's task 6.14d).
                .onChange(of: model.selectedIndex) { _, index in
                    if model.items.indices.contains(index) {
                        proxy.scrollTo(model.items[index].id)
                    }
                }
            }
            Divider().overlay(DesignTokens.Colors.border)
            Text("↑↓ move  ↩ insert  ⎋ close  ⌃Space suggest")
                .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.horizontal, DesignTokens.Spacing.sp2)
                .padding(.vertical, DesignTokens.Spacing.sp1)
                .accessibilityHidden(true)
        }
        .frame(width: Self.width, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel).strokeBorder(
                DesignTokens.Colors.border,
                lineWidth: 1
            )
        )
        .tokenShadow(.popover)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("SQL autocomplete")
    }
}

extension DataFormat {
    /// `12 rows · 4 ms`, with `first 1,000 shown` when capped.
    static func queryStatus(_ result: QueryResult) -> String {
        let rows = result.rows.count == 1 ? "1 row" : "\(count(result.rows.count)) rows"
        let millis = Double(result.duration.components.attoseconds) / 1e15
            + Double(result.duration.components.seconds) * 1000
        let time = millis < 1 ? "<1 ms" : "\(Int(millis.rounded())) ms"
        return result.isTruncated ? "first \(rows) shown · \(time)" : "\(rows) · \(time)"
    }

    /// SQLite's message, with `line L, column C` when SQLite reported where.
    static func queryErrorText(_ error: QueryError, sql: String) -> String {
        guard let offset = error.offset, let position = position(ofUTF8Offset: offset, in: sql) else {
            return error.message
        }
        return "\(error.message) (line \(position.line), column \(position.column))"
    }

    /// 1-based line and column of a UTF-8 byte offset.
    static func position(ofUTF8Offset offset: Int, in text: String) -> (line: Int, column: Int)? {
        let bytes = Array(text.utf8)
        guard offset >= 0, offset <= bytes.count else { return nil }
        let head = String(bytes: bytes[..<offset], encoding: .utf8) ?? ""
        let lines = head.split(separator: "\n", omittingEmptySubsequences: false)
        return (lines.count, (lines.last?.count ?? 0) + 1)
    }
}
