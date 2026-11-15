// GeneralPane — slice-7 rows, the Security group (D-133), default theme and the Location group (DESIGN §10).

import SwiftUI

struct GeneralPane: View {
    let model: AppModel
    @Bindable var settings: SettingsModel
    @State private var startup: StartupModel

    init(model: AppModel, settings: SettingsModel) {
        self.model = model
        self.settings = settings
        _startup = State(initialValue: StartupModel(app: model))
    }

    var body: some View {
        PaneScaffold(title: "General") {
            startupGroup
            powerGroup
            securityGroup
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
        .task {
            startup.refresh()
            await settings.loadLocation()
        }
    }

    private func binding(_ get: @escaping () -> Bool, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: get, set: set)
    }

    private var startupGroup: some View {
        SettingsGroup(title: "Startup") {
            LabeledRow("Launch at login") {
                AccentSwitch(
                    "Launch at login",
                    isOn: binding({ startup.status.loginItem == .enabled }, { startup.setLoginItem($0) })
                )
                .disabled(!startup.loginItemAvailable)
            }
            if let note = startup.loginItemNote {
                SettingsNote(text: note)
            }
            if startup.status.loginItem == .requiresApproval {
                LabeledRow("") {
                    Button("Open Login Items…") { startup.openLoginItems() }
                        .buttonStyle(TextButtonStyle())
                }
            }
            if let message = startup.loginItemMessage {
                SettingsNote(text: message, tone: .danger)
            }
            LabeledRow("Menu-bar mode") {
                AccentSwitch(
                    "Menu-bar mode",
                    isOn: binding({ startup.status.menuBarMode }, { startup.setMenuBarMode($0) })
                )
                .disabled(!startup.menuBarAvailable)
            }
            SettingsNote(
                text: startup.menuBarAvailable
                    ? "Keeps Sereno running in the menu bar when the window is closed."
                    : "Needs the macOSBridge bundle, which did not load."
            )
            LabeledRow("Show in Dock") {
                AccentSwitch(
                    "Show in Dock",
                    isOn: binding({ startup.status.showInDock }, { startup.setShowInDock($0) })
                )
                .disabled(!startup.showInDockEnabled)
            }
            if !startup.showInDockEnabled {
                SettingsNote(text: "Turn on menu-bar mode first so Sereno stays reachable.")
            }
        }
    }

    private var powerGroup: some View {
        SettingsGroup(title: "Power") {
            LabeledRow("Keep awake") {
                AccentSwitch(
                    "Keep this Mac awake while Sereno runs",
                    isOn: binding({ startup.status.keepAwake }, { startup.setKeepAwake($0) }),
                    showsLabel: true
                )
                .disabled(!startup.keepAwakeAvailable)
            }
            SettingsNote(text: "Prevents idle sleep while Sereno runs. On battery this costs charge.")
            if let line = startup.sleepPolicyLine {
                SettingsNote(text: line)
            }
        }
    }

    /// D-133: the Touch ID switch, or the one note that stands in for it when the Mac cannot confirm.
    private var securityGroup: some View {
        SettingsGroup(title: "Security") {
            if startup.showsSensitiveSwitch {
                LabeledRow("Touch ID") {
                    AccentSwitch(
                        "Confirm sensitive actions with Touch ID",
                        isOn: binding(
                            { startup.sensitiveConfirmationOn },
                            { on in Task { await startup.setConfirmSensitiveActions(on) } }
                        ),
                        showsLabel: true
                    )
                }
            }
            SettingsNote(text: startup.sensitiveNote)
        }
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
