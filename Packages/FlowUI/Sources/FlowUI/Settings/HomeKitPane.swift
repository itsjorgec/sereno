// HomeKitPane — connection state and the recovery path (DESIGN §10; wording matches FirstLaunchView).

import DeviceKit
import FlowServices
import SwiftUI

struct HomeKitPane: View {
    let model: AppModel
    @State private var resubscribed = false

    private var status: RuntimeStatus {
        model.observer.status
    }

    private var health: HomeKitHealth? {
        status.homeKitHealth
    }

    private var state: BackendState {
        health?.state ?? status.backendStates.values.first ?? .disconnected
    }

    private var isDenied: Bool {
        if case .denied = health?.authorization {
            return true
        }
        return state == .notAuthorized
    }

    var body: some View {
        PaneScaffold(title: "HomeKit") {
            SettingsGroup(title: "Connection") {
                LabeledRow("State") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        StatusDot(dotKind)
                        Text(HomeKitPaneText.stateText(state)).font(DesignTokens.Typography.body)
                    }
                }
                if !HomeScope.showsPicker(status.homes) {
                    LabeledRow("Home") { value(health?.homeName ?? "—") }
                }
                LabeledRow("Last event") { value(HomeKitPaneText.lastEvent(health?.lastEventAt)) }
                LabeledRow("Subscriptions") { value(String(health?.subscriptionCount ?? 0)) }
                LabeledRow("Reachable") { value(String(health?.reachableCount ?? 0)) }
                LabeledRow("Unreachable") { value(String(health?.unreachableCount ?? 0)) }
                if let error = health?.lastError {
                    SettingsNote(text: error, tone: .danger)
                }
            }
            if HomeScope.showsPicker(status.homes) {
                SettingsGroup(title: "Homes") {
                    ForEach(HomeScope.sorted(status.homes)) { home in
                        LabeledRow(home.name) {
                            HStack(spacing: DesignTokens.Spacing.sp2) {
                                value(HomeKitHomesText.counts(home))
                                ForEach(HomeKitHomesText.tags(home), id: \.self) { tag in
                                    BadgePill(tag, accessibilityLabel: tag)
                                }
                            }
                        }
                    }
                    SettingsNote(
                        text: "Every home's enabled Flows run whichever home the window shows. The menu bar counts "
                            + "all homes."
                    )
                }
            }
            if isDenied {
                SettingsGroup(title: "Access") {
                    SettingsNote(
                        text: "Sereno needs HomeKit access to read your devices and run Flows that control them. "
                            + "Open System Settings › Privacy & Security › HomeKit, turn on Sereno, then return here.",
                        tone: .warning
                    )
                }
            }
            SettingsGroup(title: "Actions") {
                LabeledRow("") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        Button("Re-subscribe all") {
                            Task {
                                await model.runtime.wake()
                                resubscribed = true
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        OpenSystemSettingsButton(
                            title: "Open HomeKit privacy settings…",
                            link: SettingsLinks.homeKit
                        )
                        .help("Open System Settings › Privacy & Security › HomeKit")
                    }
                }
                if resubscribed {
                    SettingsNote(text: "Re-subscribing. Counts update in a moment.")
                }
            }
        }
    }

    private var dotKind: StatusDot.Kind {
        switch state {
        case .connected: .ok
        case .connecting, .reconnecting: .running
        case .notAuthorized: .error
        case .disconnected: .never
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.textPrimary)
    }
}

enum HomeKitPaneText {
    static func stateText(_ state: BackendState) -> String {
        switch state {
        case .disconnected: "Disconnected"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .reconnecting: "Reconnecting"
        case .notAuthorized: "Not authorized"
        }
    }

    static func lastEvent(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "No events yet" }
        return DataFormat.relative(date, now: now)
    }
}

#Preview("HomeKit") {
    HomeKitPane(model: ShellPreview.model())
        .frame(width: 600, height: 480)
}
