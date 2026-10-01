// AdvancedPane — retention, concurrency and the slice-7 export rows (DESIGN §10).

import SwiftUI

struct AdvancedPane: View {
    @Bindable var settings: SettingsModel

    var body: some View {
        PaneScaffold(title: "Advanced") {
            SettingsGroup(title: "Run history") {
                LabeledRow("Keep runs", message: settings.retention.daysMessage.map { .error($0) }) {
                    unitField("Days", text: $settings.retention.daysText, unit: "days")
                }
                LabeledRow("Size cap", message: settings.retention.megabytesMessage.map { .error($0) }) {
                    unitField("Size cap", text: $settings.retention.megabytesText, unit: "MB")
                }
                LabeledRow("Stored now") {
                    Text(settings.payloadBytes.map(ByteText.string) ?? "—").font(DesignTokens.Typography.body)
                }
                LabeledRow("") {
                    Button("Prune now") { Task { await settings.pruneNow() } }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if let note = settings.pruneNote {
                    SettingsNote(text: note)
                }
            }
            SettingsGroup(title: "Engine") {
                LabeledRow("Max concurrent", message: settings.retention.concurrentMessage.map { .error($0) }) {
                    unitField("Max concurrent runs", text: $settings.retention.concurrentText, unit: "runs")
                }
                SettingsNote(text: "Takes effect on restart.")
                LabeledRow("") {
                    Button("Save") { Task { await settings.saveAdvanced() } }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if let note = settings.advancedNote {
                    SettingsNote(text: note)
                }
            }
            SettingsGroup(title: "Export") {
                ComingSoonRow(label: "Diagnostics", detail: "Export diagnostics… arrives in slice 7")
                ComingSoonRow(label: "Everything", detail: "Export everything… arrives in slice 7")
            }
        }
        .task { await settings.loadAdvanced() }
    }

    private func unitField(_ label: String, text: Binding<String>, unit: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            TextFieldControl(label, text: text).frame(width: 90)
            Text(unit).font(DesignTokens.Typography.subtitle).foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}

#Preview("Advanced") {
    let model = ShellPreview.model()
    AdvancedPane(settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 560)
}
