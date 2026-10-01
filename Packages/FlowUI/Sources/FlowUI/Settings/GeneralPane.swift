// GeneralPane — slice-7 rows, default theme and the Location group (DESIGN §10).

import SwiftUI

struct GeneralPane: View {
    let model: AppModel
    @Bindable var settings: SettingsModel

    var body: some View {
        PaneScaffold(title: "General") {
            SettingsGroup(title: "Startup") {
                ComingSoonRow(label: "Launch at login", detail: "Arrives in slice 7")
                ComingSoonRow(label: "Menu-bar mode", detail: "Arrives in slice 7")
                ComingSoonRow(label: "Show in Dock", detail: "Arrives in slice 7")
            }
            SettingsGroup(title: "Appearance") {
                LabeledRow("Default theme") {
                    SegmentedControl(
                        selection: Bindable(model).theme, options: ThemePreference.allCases,
                        accessibilityLabel: "Default theme"
                    ) { $0.rawValue.capitalized }
                }
            }
            locationGroup
        }
        .task { await settings.loadLocation() }
    }

    private var locationGroup: some View {
        SettingsGroup(title: "Location") {
            LabeledRow("Latitude", message: settings.location.latitudeMessage.map { .error($0) }) {
                TextFieldControl("Latitude", text: $settings.location.latitudeText, placeholder: "41.8781")
                    .frame(width: 140)
            }
            LabeledRow("Longitude", message: settings.location.longitudeMessage.map { .error($0) }) {
                TextFieldControl("Longitude", text: $settings.location.longitudeText, placeholder: "-87.6298")
                    .frame(width: 140)
            }
            LabeledRow("") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Button("Save") { Task { await settings.saveLocation() } }
                        .buttonStyle(PrimaryButtonStyle())
                    Button("Clear") { Task { await settings.clearLocation() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(settings.storedLocation == nil && settings.location.outcome == .empty)
                }
            }
            LabeledRow("") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Button("Prefill from time zone") { Task { await settings.prefillFromTimeZone() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(settings.timeZoneCentroid == nil)
                    Button("Use my location") { Task { await settings.useMyLocation() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(settings.locationBusy)
                }
            }
            if let centroid = settings.timeZoneCentroid {
                SettingsNote(text: "Time zone prefill uses \(centroid.city), approximate — adjust if needed.")
            } else {
                SettingsNote(
                    text: "Your time zone isn’t in the prefill table. Enter coordinates or use your location."
                )
            }
            if let note = settings.locationNote {
                SettingsNote(text: note)
            }
            SettingsNote(text: settings.solarLine)
        }
    }
}

#Preview("General") {
    let model = ShellPreview.model()
    GeneralPane(model: model, settings: SettingsModel(runtime: model.runtime, locationProvider: StubLocationProvider()))
        .frame(width: 600, height: 560)
}
