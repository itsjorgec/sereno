// PanelEditorSheet — add or edit one dashboard panel (D-66, ADR 0031 §1, §3). Title, visualization, SQL with
// the Data tab's autocomplete, a live preview, the refresh interval and the visualization's options. The
// sheet never writes: Save hands the edited panel to `onSave` and the shell's document saves it.
//
// Width: `DesignTokens.Metrics.sheetWidth` until 8.6 adds a `dashboardEditorWidth` token (the SQL editor and the
// preview grid want more than 440 pt).

import FlowEngine
import FlowStore
import SwiftUI

public struct PanelEditorSheet: View {
    @State private var model: PanelEditorModel
    private let autocomplete: SQLAutocompleteModel
    private let onSave: (Panel) -> Void
    private let onCancel: () -> Void

    /// - Parameters:
    ///   - panel: the draft start (a new panel, or a copy of the one being edited).
    ///   - columns: the dashboard's grid columns, for the Save gate.
    ///   - autocomplete: the Data tab's schema-aware completion model.
    ///   - preview: runs a panel's query; the shell passes `runtime.runPanelQuery`.
    ///   - onSave: receives the edited panel.
    ///   - onCancel: dismisses without saving.
    public init(
        panel: Panel, columns: Int, autocomplete: SQLAutocompleteModel,
        preview: @escaping @Sendable (Panel) async throws -> QueryResult,
        onSave: @escaping (Panel) -> Void, onCancel: @escaping () -> Void
    ) {
        _model = State(initialValue: PanelEditorModel(panel: panel, columns: columns, preview: preview))
        self.autocomplete = autocomplete
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                    fields
                }
                .padding(DesignTokens.Spacing.sp4)
            }
            footer
        }
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surface)
        .task { await model.runPreview() }
    }

    @ViewBuilder
    private var fields: some View {
        LabeledRow("Title") {
            TextFieldControl(
                "Title", text: Binding(get: { model.title }, set: { model.title = $0 }),
                placeholder: "Untitled panel"
            )
        }
        LabeledRow("Visualization") {
            SegmentedControl(
                selection: Binding(get: { model.visualization }, set: { model.setVisualization($0) }),
                options: Visualization.allCases, accessibilityLabel: "Visualization", title: Self.title(of:)
            )
        }
        StackedRow("SQL") {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                SQLEditor(
                    text: Binding(get: { model.sql }, set: { model.sql = $0 }),
                    autocomplete: autocomplete,
                    onRun: { Task { await model.runPreview() } },
                    onEditingChanged: { model.isEditingSQL = $0 }
                )
                .frame(height: DesignTokens.Metrics.rowHeight * 5)
                .background(
                    DesignTokens.Colors.surface,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(
                        model.previewState.isFailure ? DesignTokens.Colors.danger : DesignTokens.Colors.border
                    )
                )
                .accessibilityLabel("SQL query")
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text(PanelEditorModel.sqlHelp)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    SecondaryButton("Run", systemImage: "play.fill", density: .dense) {
                        Task { await model.runPreview() }
                    }
                    .disabled(!model.canPreview || model.previewState == .running)
                }
            }
        }
        StackedRow("Preview") { PanelPreviewPane(state: model.previewState) }
        LabeledRow("Refresh") {
            PopupButton(
                selection: Binding(
                    get: { PanelEditorModel.refreshTag(model.refreshSeconds) },
                    set: { model.refreshSeconds = $0.flatMap(PanelEditorModel.refreshSeconds(forTag:)) }
                ),
                items: model.refreshChoices.map {
                    PopupItem(PanelEditorModel.refreshTag($0), title: PanelEditorModel.refreshLabel($0))
                },
                accessibilityLabel: "Refresh"
            )
        }
        PanelOptionsForm(model: model)
    }

    private var footer: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            if let blocker = model.saveBlocker {
                Text(blocker)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button("Cancel", action: onCancel)
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button("Save") { onSave(model.panel) }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(model.isEditingSQL ? nil : KeyboardShortcut(.return, modifiers: .command))
                .disabled(!model.canSave)
        }
        .padding(DesignTokens.Spacing.sp4)
        .overlay(alignment: .top) { DesignTokens.Colors.border.frame(height: DesignTokens.Metrics.hairline) }
    }

    static func title(of visualization: Visualization) -> String {
        switch visualization {
        case .stat: "Stat"
        case .table: "Table"
        case .bar: "Bar"
        case .line: "Line"
        }
    }
}

extension PanelPreviewState {
    var isFailure: Bool {
        if case .failed = self {
            true
        } else {
            false
        }
    }
}

#Preview("Panel editor") {
    let schema = [SQLSchemaTable(name: "builtin_device_events", rowCount: 12, columns: [
        GridColumn(name: "device", type: .text), GridColumn(name: "value", type: .number),
    ])]
    let panel = Panel(
        title: "Events", frame: GridFrame(x: 0, y: 0, width: 4, height: 3), visualization: .bar,
        sql: "SELECT device, count(*) AS n FROM builtin_device_events GROUP BY device"
    )
    return ControlPreviewPair {
        PanelEditorSheet(
            panel: panel, columns: 12, autocomplete: SQLAutocompleteModel(schema: schema),
            preview: { _ in
                QueryResult(
                    columns: [.init(name: "device", type: .text), .init(name: "n", type: .number)],
                    rows: [["Porch", 12], ["Garage", 7]], isTruncated: false, duration: .milliseconds(3)
                )
            },
            onSave: { _ in }, onCancel: {}
        )
    }
}
