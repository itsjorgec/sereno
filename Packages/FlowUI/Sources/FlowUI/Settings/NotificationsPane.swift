// NotificationsPane — permission state, the prompt and a test notification (DESIGN §10).

import FlowServices
import SwiftUI

struct NotificationsPane: View {
    @Bindable var settings: SettingsModel

    var body: some View {
        PaneScaffold(title: "Notifications") {
            SettingsGroup(title: "Permission") {
                LabeledRow("Status") {
                    Text(NotificationsPaneText.status(settings.authorization))
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(settings.authorization == .denied
                            ? DesignTokens.Colors.danger : DesignTokens.Colors.textPrimary)
                }
                if settings.authorization == .notDetermined {
                    LabeledRow("") {
                        Button("Allow notifications") { Task { await settings.requestAuthorization() } }
                            .buttonStyle(PrimaryButtonStyle())
                    }
                }
                if settings.authorization == .denied {
                    SettingsNote(
                        text: "Notify actions cannot show anything. Open System Settings › Notifications › Sereno "
                            + "and allow notifications.",
                        tone: .danger
                    )
                    LabeledRow("") {
                        OpenSystemSettingsButton(
                            title: "Open System Settings › Notifications", link: SettingsLinks.notifications
                        )
                    }
                }
            }
            SettingsGroup(title: "Test") {
                LabeledRow("") {
                    Button("Send test notification") { Task { await settings.sendTestNotification() } }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if let result = settings.testResult {
                    SettingsNote(text: result)
                }
            }
        }
        .task { await settings.refreshAuthorization() }
    }
}

enum NotificationsPaneText {
    static func status(_ authorization: NotificationAuthorization?) -> String {
        switch authorization {
        case nil: "Checking…"
        case .authorized: "Allowed"
        case .denied: "Not allowed"
        case .notDetermined: "Not asked yet"
        }
    }
}

#Preview("Notifications") {
    let model = ShellPreview.model()
    NotificationsPane(settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 400)
}
