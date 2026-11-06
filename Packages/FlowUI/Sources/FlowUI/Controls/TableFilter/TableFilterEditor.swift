// TableFilterEditor — the one Filter popover of the app (DESIGN §10, D-103; mockup 04 `.popover`): Column, an
// operator chosen from the column's type, and a value (two for "between"). The Data table and every section table
// open it from their Filter button and from a chip. One ⎋ closes it from a focused field (`.escapeAction`); ↩ in a
// value field applies, as does the default-action Apply button.

import FlowStore
import SwiftUI

/// Adds or edits one filter chip.
struct TableFilterEditor: View {
    let columns: [TableFilterColumn]
    /// Section tables refuse a value their column cannot read (the message under the field, Apply off), since an
    /// in-memory filter has no query to fail; the Data table lets FlowStore report it.
    let refusesInvalidValues: Bool
    var onApply: (RowFilter) -> Void
    @State private var draft: RowFilter
    @Environment(\.dismiss) private var dismiss

    /// - Parameter defaultColumn: the column a new filter starts on; the first column when `nil` or unknown.
    init(
        columns: [TableFilterColumn], filter: RowFilter?, defaultColumn: String? = nil,
        refusesInvalidValues: Bool = false, onApply: @escaping (RowFilter) -> Void
    ) {
        self.columns = columns
        self.refusesInvalidValues = refusesInvalidValues
        self.onApply = onApply
        let first = columns.first { $0.id == defaultColumn } ?? columns.first
        _draft = State(initialValue: filter ?? RowFilter(
            column: first?.id ?? "id",
            op: RowFilter.Operator.operators(for: first?.type ?? .number)[0]
        ))
    }

    private var column: TableFilterColumn? {
        columns.first { $0.id == draft.column }
    }

    private var type: ColumnType {
        column?.type ?? .text
    }

    private var operators: [RowFilter.Operator] {
        RowFilter.Operator.operators(for: type)
    }

    /// Why the draft cannot be applied, when this editor refuses invalid values.
    private var problem: String? {
        guard refusesInvalidValues, let column else { return nil }
        return TableFilterMatcher.problem(with: draft, column: column)
    }

    /// The message under the fields: only once something is typed, so an empty field is not an error yet.
    private var shownProblem: String? {
        let typed = [draft.value, draft.secondValue].prefix(draft.op.valueCount)
            .contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return typed ? problem : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            DataPopoverTitle("Filter")
            LabeledRow("Column") {
                PopupButton(
                    selection: Binding(get: { draft.column }, set: { name in
                        guard let name else { return }
                        draft.column = name
                        if !operators.contains(draft.op) {
                            draft.op = operators[0]
                        }
                    }),
                    items: columns.map { PopupItem($0.id, title: $0.menuTitle) },
                    accessibilityLabel: "Column"
                )
            }
            LabeledRow("Operator") {
                PopupButton(
                    selection: Binding(get: { draft.op }, set: {
                        if let op = $0 {
                            draft.op = op
                        }
                    }),
                    items: operators.map { PopupItem($0, title: $0.label) },
                    accessibilityLabel: "Operator"
                )
            }
            if draft.op.valueCount > 0 {
                LabeledRow(type == .json ? "Key" : "Value") { valueField($draft.value) }
            }
            if draft.op.valueCount > 1 {
                LabeledRow("And") { valueField($draft.secondValue) }
            }
            if let shownProblem {
                FieldMessageText(text: shownProblem)
            }
            HStack {
                Spacer()
                PrimaryButton("Apply", density: .dense) { apply() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: DesignTokens.Metrics.detailPanelWidth)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
    }

    private func apply() {
        guard problem == nil else { return }
        onApply(draft)
    }

    private func valueField(_ text: Binding<String>) -> some View {
        RoundedTextField(column?.placeholder ?? Self.placeholder(for: type), text: text, monospaced: true) { apply() }
    }

    /// The value field's placeholder for a type (the Data table's since D-33).
    nonisolated static func placeholder(for type: ColumnType) -> String {
        switch type {
        case .number: "42"
        case .datetime: "2026-09-30 or ISO-8601"
        case .json: "key"
        case .text, .boolean: "text"
        }
    }
}

#Preview("Filter editor") {
    ControlPreviewPair {
        TableFilterEditor(
            columns: [
                TableFilterColumn(id: "name", title: "Name", type: .text),
                TableFilterColumn(id: "rows", title: "Rows", type: .number),
                TableFilterColumn(id: "size", title: "Size", type: .number, placeholder: "bytes, e.g. 2048"),
            ],
            filter: RowFilter(column: "rows", op: .gt, value: "abc"), refusesInvalidValues: true, onApply: { _ in }
        )
    }
}
