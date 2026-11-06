// TableFilterEditor — the one Filter popover of the app (DESIGN §10, D-103; mockup 04 `.popover`): Column, an
// operator chosen from the column's type, and a value (two for "between"). The Data table and every section table
// open it from their Filter button and from a chip. One ⎋ closes it from a focused field (`.escapeAction`); ↩ in a
// value field applies, as does the default-action Apply button. "is any of" / "is none of" (D-106) show the header
// menu's value checklist instead of a value field (`TableValueChecklist` over a plain `TableValueSelection`: the
// ticks start empty), when the table gives a value source; without one they are not offered. "on" (local days, the
// header menu's From / To) labels its fields From and To and reads them as the menu does (`TableDayInput`).
// "before" / "after" / "between" on a date column read a day in the same forms (it becomes a local day,
// `RowListSQL.dateCondition`) or a full timestamp (an instant), in every table, with the menu's message otherwise.

import FlowStore
import SwiftUI

/// Adds or edits one filter chip.
struct TableFilterEditor: View {
    let columns: [TableFilterColumn]
    /// Section tables refuse a value their column cannot read (the message under the field, Apply off), since an
    /// in-memory filter has no query to fail; the Data table lets FlowStore report it.
    let refusesInvalidValues: Bool
    let values: ((TableValueQuery) async -> TableValueList)?
    let tableFilters: [RowFilter]
    var onApply: (RowFilter) -> Void
    @State private var draft: RowFilter
    /// The checklist of a list operator; rebuilt when the column or the operator changes.
    @State private var checklist: TableValueSelection
    @Environment(\.dismiss) private var dismiss

    /// - Parameter defaultColumn: the column a new filter starts on; the first column when `nil` or unknown.
    init(
        columns: [TableFilterColumn], filter: RowFilter?, defaultColumn: String? = nil,
        refusesInvalidValues: Bool = false, values: ((TableValueQuery) async -> TableValueList)? = nil,
        tableFilters: [RowFilter] = [], onApply: @escaping (RowFilter) -> Void
    ) {
        self.columns = columns
        self.refusesInvalidValues = refusesInvalidValues
        self.values = values
        self.tableFilters = tableFilters
        self.onApply = onApply
        let first = columns.first { $0.id == defaultColumn } ?? columns.first
        let draft = filter ?? RowFilter(
            column: first?.id ?? "id",
            op: RowFilter.Operator.operators(for: first?.type ?? .number)[0]
        )
        _draft = State(initialValue: draft)
        let type = columns.first { $0.id == draft.column }?.type ?? .text
        _checklist = State(initialValue: TableValueSelection(type: type, ticked: draft.values))
    }

    private var column: TableFilterColumn? {
        columns.first { $0.id == draft.column }
    }

    private var type: ColumnType {
        column?.type ?? .text
    }

    private var operators: [RowFilter.Operator] {
        Self.operators(for: type, hasValueLists: values != nil)
    }

    /// The column type's operators; the list operators only when the table can list values.
    nonisolated static func operators(for type: ColumnType, hasValueLists: Bool) -> [RowFilter.Operator] {
        RowFilter.Operator.operators(for: type).filter { hasValueLists || !$0.takesValueList }
    }

    /// The filter Apply would add: a list operator carries the ticked values; "on" carries its days as keys.
    private var staged: RowFilter {
        if draft.op == .onDays {
            var filter = draft
            let condition = TableHeaderCondition(type: .datetime, filter: draft)
            if let days = condition.filter(column: draft.column, type: .datetime, id: draft.id) {
                filter.value = days.value
                filter.secondValue = days.secondValue
            }
            return filter
        }
        if TableDayInput.takesBounds(draft.op, type: type) {
            return Self.boundFilter(draft)
        }
        guard draft.op.takesValueList else { return draft }
        var filter = draft
        filter.value = ""
        filter.secondValue = ""
        if case let .anyOf(keys) = checklist.outcome {
            filter.values = keys
        }
        return filter
    }

    /// Why the draft cannot be applied, when this editor refuses invalid values (a list must tick something).
    private var problem: String? {
        if draft.op.takesValueList, checklist.isEmptyOutcome {
            return ""
        }
        if draft.op == .onDays {
            let condition = TableHeaderCondition(type: .datetime, filter: draft)
            if let problem = condition.problem(type: .datetime) {
                return problem
            }
            return condition.filter(column: draft.column, type: .datetime) == nil ? "" : nil
        }
        if TableDayInput.takesBounds(draft.op, type: type) {
            return Self.boundProblem(draft)
        }
        guard refusesInvalidValues, let column else { return nil }
        return TableFilterMatcher.problem(with: staged, column: column)
    }

    /// `filter` with the operator `op`, dropping what the new operator does not take: a list's ticked values when it
    /// is not a list operator (an "is any of" chip switched to "is" must not carry its list on), the typed values
    /// when it is one.
    nonisolated static func changing(_ filter: RowFilter, to op: RowFilter.Operator) -> RowFilter {
        var result = filter
        result.op = op
        if op.takesValueList {
            result.value = ""
            result.secondValue = ""
        } else {
            result.values = []
        }
        return result
    }

    /// "before" / "after" / "between" on a date column with each typed day as its key ("11/6/2026" → "2026-11-06");
    /// a timestamp, or text that is neither, is kept as typed.
    nonisolated static func boundFilter(_ draft: RowFilter, locale: Locale = .current) -> RowFilter {
        var filter = draft
        filter.value = TableDayInput.boundValue(draft.value, locale: locale) ?? draft.value
        if draft.op == .between {
            filter.secondValue = TableDayInput.boundValue(draft.secondValue, locale: locale) ?? draft.secondValue
        }
        return filter
    }

    /// Why "before" / "after" / "between" on a date column cannot apply: an unreadable value (the header menu's
    /// message), or "" while a field is empty. The same rule in every table, whether or not it refuses other values.
    nonisolated static func boundProblem(_ filter: RowFilter, locale: Locale = .current) -> String? {
        let texts = [filter.value, filter.secondValue].prefix(filter.op.valueCount)
        for text in texts where TableDayInput.boundValue(text, locale: locale) == nil {
            return TableDayInput.message(for: text.trimmingCharacters(in: .whitespaces), locale: locale)
        }
        return texts.contains { TableDayInput.boundValue($0, locale: locale) == "" } ? "" : nil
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
                        resetChecklist()
                    }),
                    items: columns.map { PopupItem($0.id, title: $0.menuTitle) },
                    accessibilityLabel: "Column"
                )
            }
            LabeledRow("Operator") {
                PopupButton(
                    selection: Binding(get: { draft.op }, set: {
                        if let op = $0 {
                            draft = Self.changing(draft, to: op)
                        }
                    }),
                    items: operators.map { PopupItem($0, title: $0.label) },
                    accessibilityLabel: "Operator"
                )
            }
            if draft.op.takesValueList, values != nil {
                TableValueChecklist(
                    selection: checklist, columnTitle: column?.title ?? draft.column, listHeight:
                    DesignTokens.Metrics.HeaderMenu.editorListHeight,
                    onTerm: { checklist.setTerm($0) }, onToggle: { checklist.toggle($0) },
                    onToggleAll: { checklist.toggleAll() }, onSubmit: apply, onEscape: { dismiss() }
                )
                .task(id: valueQuery) { await loadValues() }
            }
            if draft.op.valueCount > 0 {
                LabeledRow(draft.op == .onDays ? "From" : (type == .json ? "Key" : "Value")) {
                    valueField($draft.value)
                }
            }
            if draft.op.valueCount > 1 {
                LabeledRow(draft.op == .onDays ? "To" : "And") { valueField($draft.secondValue) }
            }
            if let shownProblem, !shownProblem.isEmpty {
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
        onApply(staged)
    }

    private func resetChecklist() {
        checklist = TableValueSelection(type: type, ticked: [])
    }

    private var valueQuery: TableValueQuery {
        TableValueQuery(
            column: draft.column, search: checklist.term,
            otherFilters: tableFilters.filter { $0.column != draft.column }
        )
    }

    private func loadValues() async {
        guard let values else { return }
        if !checklist.list.items.isEmpty || checklist.isSearching {
            try? await Task.sleep(for: DesignTokens.Metrics.HeaderMenu.searchDebounce)
        }
        guard !Task.isCancelled else { return }
        let list = await values(valueQuery)
        guard !Task.isCancelled else { return }
        checklist.setList(list)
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
