// DataPopovers — the Filter editor (column · operator per type · value) and the Columns popover (show/hide,
// reorder, pin id, Promote to column) of the Data table view (DESIGN §10; mockup 04 `.popover`). One ⎋ closes either
// popover from a focused field (`.escapeAction`).

import FlowStore
import SwiftUI

/// Adds or edits one filter chip.
struct DataFilterEditor: View {
    let columns: [GridColumn]
    var onApply: (RowFilter) -> Void
    @State private var draft: RowFilter
    @Environment(\.dismiss) private var dismiss

    init(columns: [GridColumn], filter: RowFilter?, onApply: @escaping (RowFilter) -> Void) {
        self.columns = columns
        self.onApply = onApply
        let first = columns.first { $0.isGenerated } ?? columns.first
        _draft = State(initialValue: filter ?? RowFilter(
            column: first?.name ?? "id",
            op: RowFilter.Operator.operators(for: first?.type ?? .number)[0]
        ))
    }

    private var type: ColumnType {
        columns.first { $0.name == draft.column }?.type ?? .text
    }

    private var operators: [RowFilter.Operator] {
        RowFilter.Operator.operators(for: type)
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
                    items: columns.map { PopupItem($0.name, title: "\($0.name)  \($0.typeTag)") },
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
            HStack {
                Spacer()
                PrimaryButton("Apply", density: .dense) { onApply(draft) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: DesignTokens.Metrics.detailPanelWidth)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
    }

    private func valueField(_ text: Binding<String>) -> some View {
        RoundedTextField(placeholder, text: text, monospaced: true) { onApply(draft) }
    }

    private var placeholder: String {
        switch type {
        case .number: "42"
        case .datetime: "2026-09-30 or ISO-8601"
        case .json: "key"
        case .text, .boolean: "text"
        }
    }
}

/// Section title inside a Data popover (mockup 04 `.pop-title`).
struct DataPopoverTitle: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }
}

/// Show/hide, reorder and pin columns, and promote a `data` key to a column.
struct DataColumnsPopover: View {
    @Bindable var model: DataModel
    @State private var promoteKey = ""
    @State private var promoteType: ColumnType = .text
    @State private var promoteError: String?
    @Environment(\.dismiss) private var dismiss

    private var columns: [GridColumn] {
        let all = model.columns.map(GridColumn.init)
        let byName = Dictionary(all.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return model.grid.columnOrder.compactMap { byName[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            DataPopoverTitle("Columns")
            VStack(spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    columnRow(column, index: index)
                }
            }
            AccentSwitch("Pin id at the left edge", isOn: $model.grid.pinID, showsLabel: true)
            if !model.isBuiltIn {
                promoteSection
            }
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: DesignTokens.Metrics.detailPanelWidth)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { dismiss() }
    }

    private var promoteSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            Divider()
            DataPopoverTitle("Promote to column")
            Text("Adds an indexed column computed from a key in data. Existing rows keep their data.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                RoundedTextField("key", text: $promoteKey, monospaced: true)
                PopupButton(
                    selection: Binding(get: { promoteType }, set: {
                        if let type = $0 {
                            promoteType = type
                        }
                    }),
                    items: ColumnType.allCases.filter { $0 != .json }.map { PopupItem($0, title: $0.rawValue) },
                    accessibilityLabel: "Column type"
                )
                .frame(width: DesignTokens.Metrics.rowHeight * 4)
                PrimaryButton("Promote", density: .dense) { promote() }
                    .disabled(!SQLIdentifier.isValid(promoteKey))
            }
            if !model.promotableKeys.isEmpty {
                ChipRow {
                    ForEach(model.promotableKeys, id: \.self) { key in
                        Button {
                            promoteKey = key
                            promoteType = DataFormat.suggestedType(for: key, in: model.pageDataValues)
                        } label: {
                            Chip(key, style: key == promoteKey ? .accent : .neutral)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let promoteError {
                FieldMessageText(text: promoteError)
            }
        }
    }

    private func columnRow(_ column: GridColumn, index: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Toggle(isOn: Binding(
                get: { !model.grid.hidden.contains(column.name) },
                set: { model.grid.setHidden(column.name, !$0) }
            )) {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text(column.name).font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
                    Text(column.typeTag)
                        .font(DesignTokens.Typography.ui(DataMetrics.badgeSize))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                    if column.name == "id", model.grid.pinID {
                        Image(systemName: "pin.fill")
                            .font(DesignTokens.Typography.ui(DataMetrics.badgeSize))
                            .foregroundStyle(DesignTokens.Colors.accent)
                            .accessibilityLabel("Pinned")
                    }
                }
            }
            .toggleStyle(.automatic)
            Spacer(minLength: 0)
            IconButton(systemImage: "chevron.up", label: "Move \(column.name) up", density: .dense) {
                model.grid.move(column.name, by: -1)
            }
            .disabled(index == 0)
            IconButton(systemImage: "chevron.down", label: "Move \(column.name) down", density: .dense) {
                model.grid.move(column.name, by: 1)
            }
            .disabled(index == columns.count - 1)
        }
        .frame(minHeight: ControlDensity.dense.height)
    }

    private func promote() {
        let key = promoteKey
        let type = promoteType
        Task {
            do {
                try await model.promote(key, type: type)
                promoteKey = ""
                promoteError = nil
            } catch {
                promoteError = String(describing: error)
            }
        }
    }
}

/// A one-line inline error under a field.
struct FieldMessageText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.danger)
            .fixedSize(horizontal: false, vertical: true)
    }
}
