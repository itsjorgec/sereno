// PanelOptionsForm — the per-visualization Options rows of the panel editor (D-66): stat unit and decimals,
// bar x and y columns, line x column and series, the Series by popup for line and bar (D-120), nothing for a table.
// Column pickers list the last preview's
// columns; before a preview they show only the current choice.

import FlowEngine
import SwiftUI

struct PanelOptionsForm: View {
    @Bindable var model: PanelEditorModel

    var body: some View {
        switch model.visualization {
        case .stat:
            LabeledRow("Unit") {
                TextFieldControl(
                    "Unit", text: Binding(get: { model.statUnit }, set: { model.statUnit = $0 }), placeholder: "%"
                )
            }
            LabeledRow("Decimals") { decimals }
        case .table:
            EmptyView()
        case .bar:
            LabeledRow("X column", message: pickerHint) {
                columnPicker("X column", selection: $model.barX, names: model.categoryColumns)
            }
            LabeledRow("Y column") {
                columnPicker("Y column", selection: $model.barY, names: model.numericColumns)
            }
            LabeledRow("Series by") { seriesBy }
        case .line:
            LabeledRow("X column", message: pickerHint) {
                columnPicker("X column", selection: $model.lineX, names: model.categoryColumns)
            }
            LabeledRow("Series") { series }
            LabeledRow("Series by") { seriesBy }
        }
    }

    private var pickerHint: FieldMessage? {
        model.previewState.result == nil ? .warning("Run the preview to choose columns.") : nil
    }

    private var decimals: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Stepper(
                value: Binding(get: { model.statDecimals ?? 0 }, set: { model.statDecimals = $0 }),
                in: 0 ... 4
            ) {
                Text(model.statDecimals.map(String.init) ?? "Auto")
                    .font(DesignTokens.Typography.body)
                    .monospacedDigit()
            }
            .fixedSize()
            .accessibilityLabel("Decimals")
            if model.statDecimals != nil {
                TextButton("Auto") { model.statDecimals = nil }
            }
        }
    }

    private func columnPicker(_ label: String, selection: Binding<String?>, names: [String]) -> some View {
        let current = selection.wrappedValue
        let all = names + (current.map { names.contains($0) ? [] : [$0] } ?? [])
        return PopupButton(
            selection: selection, items: all.map { PopupItem($0, title: $0) }, placeholder: "Choose…",
            accessibilityLabel: label
        )
        .disabled(all.isEmpty)
    }

    /// None · each text column of the last preview (and the current choice when the result lacks it).
    private var seriesBy: some View {
        let names = model.textColumns
        let current = model.seriesBy
        let all = names + (current.map { names.contains($0) ? [] : [$0] } ?? [])
        return PopupButton(
            selection: Binding(
                get: { model.seriesBy ?? PanelSeriesByChoice.none },
                set: { model.seriesBy = PanelSeriesByChoice.column(for: $0) }
            ),
            items: [PopupItem(PanelSeriesByChoice.none, title: "None")] + all.map { PopupItem($0, title: $0) },
            accessibilityLabel: "Series by"
        )
    }

    @ViewBuilder
    private var series: some View {
        let names = model.numericColumns + model.lineSeries.filter { !model.numericColumns.contains($0) }
        if names.isEmpty {
            Text("Run the preview to choose number columns.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        } else {
            ChipRow {
                ForEach(names, id: \.self) { name in
                    ToggleChip(name, isOn: model.lineSeries.contains(name)) { model.toggleSeries(name) }
                }
            }
        }
    }
}

/// The Series by popup's None row: the empty string, which no result column can be named.
enum PanelSeriesByChoice {
    static let none = ""

    /// The option value of a popup row: `nil` for None.
    static func column(for choice: String?) -> String? {
        guard let choice, !choice.isEmpty else { return nil }
        return choice
    }
}
