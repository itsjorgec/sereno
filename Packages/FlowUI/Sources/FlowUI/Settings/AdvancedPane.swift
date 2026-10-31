// AdvancedPane — retention, concurrency and the slice-7 export rows (DESIGN §10).

import DeviceKit
import SwiftUI

struct AdvancedPane: View {
    /// Drives the Export group; `nil` until `SettingsView` passes it (the export buttons are then disabled).
    var model: AppModel?
    @Bindable var settings: SettingsModel

    init(model: AppModel? = nil, settings: SettingsModel) {
        self.model = model
        self.settings = settings
    }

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
                        .help("Prunes runs, the device log and user tables by their retention settings.")
                }
                if let note = settings.pruneNote {
                    SettingsNote(text: note)
                }
            }
            SettingsGroup(title: "Device event log") {
                LabeledRow("Record device events") {
                    SwitchControl("Record device events", isOn: $settings.deviceLog.enabled)
                }
                LabeledRow("Keep events", message: settings.deviceLog.daysMessage.map { .error($0) }) {
                    unitField("Keep events", text: $settings.deviceLog.daysText, unit: "days")
                }
                LabeledRow("Size cap", message: settings.deviceLog.megabytesMessage.map { .error($0) }) {
                    unitField("Device log size cap", text: $settings.deviceLog.megabytesText, unit: "MB")
                }
                LabeledRow("Excluded capabilities") {
                    ChipRow {
                        ForEach(Capability.standard, id: \.stringValue) { capability in
                            ToggleChip(
                                capability.displayName,
                                isOn: settings.deviceLog.isExcluded(capability)
                            ) { settings.deviceLog.toggle(capability) }
                        }
                    }
                }
                if !settings.deviceLog.extraExcluded.isEmpty || !settings.deviceLog.observedExtra.isEmpty {
                    LabeledRow("Also on your devices") {
                        ChipRow {
                            ForEach(settings.deviceLog.extraExcluded, id: \.self) { slug in
                                ToggleChip(DeviceLogForm.label(slug), isOn: true) {
                                    settings.deviceLog.remove(slug: slug)
                                }
                                .help(settings.deviceLog.deviceHelp(slug))
                            }
                            ForEach(settings.deviceLog.observedExtra, id: \.self) { slug in
                                ToggleChip(DeviceLogForm.label(slug), isOn: false) {
                                    settings.deviceLog.add(slug: slug)
                                }
                                .help(settings.deviceLog.deviceHelp(slug))
                            }
                        }
                    }
                }
                SettingsNote(
                    text: "Events from these capabilities are never recorded. "
                        + "Useful for chatty meters such as power state. "
                        + "Vendor characteristics appear here once a device reports them."
                )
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
            if let model {
                ExportGroup(model: model)
            } else {
                ExportGroup.Unavailable()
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

/// Settings › Advanced › Export (ADR 0029 §2–4): both exports go through the shell's save panel.
struct ExportGroup: View {
    @State private var export: ExportModel

    init(model: AppModel) {
        _export = State(initialValue: ExportModel(app: model))
    }

    var body: some View {
        SettingsGroup(title: "Export") {
            LabeledRow("Everything") {
                Button("Export everything…") { Task { await export.exportEverything() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(export.isBusy)
            }
            LabeledRow("Diagnostics") {
                Button("Export diagnostics…") { Task { await export.exportDiagnostics() } }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(export.isBusy)
            }
            if export.isBusy {
                SettingsNote(text: "Preparing the file…")
            } else if let note = export.note {
                SettingsNote(text: note, tone: export.noteIsError ? .danger : .plain)
            }
            SettingsNote(text: Self.explanation)
        }
    }

    static let explanation = "Backups and diagnostics never contain credential values. Everything holds your Flows, "
        + "settings, credential names and tables; diagnostics add this launch's log, your devices and recent run "
        + "summaries. Read the file before you send it."

    /// The group before `SettingsView` hands the pane its `AppModel`: the rows, disabled.
    struct Unavailable: View {
        var body: some View {
            SettingsGroup(title: "Export") {
                LabeledRow("Everything") {
                    Button("Export everything…") {}.buttonStyle(SecondaryButtonStyle()).disabled(true)
                }
                LabeledRow("Diagnostics") {
                    Button("Export diagnostics…") {}.buttonStyle(SecondaryButtonStyle()).disabled(true)
                }
                SettingsNote(text: ExportGroup.explanation)
            }
        }
    }
}

#Preview("Advanced") {
    let model = ShellPreview.model()
    AdvancedPane(model: model, settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 760)
        .preferredColorScheme(.light)
}

#Preview("Advanced (dark)") {
    let model = ShellPreview.model()
    AdvancedPane(model: model, settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 760)
        .preferredColorScheme(.dark)
}

#Preview("Export group") {
    ExportGroup(model: ShellPreview.model())
        .padding(DesignTokens.Spacing.sp6)
        .frame(width: 600)
}
