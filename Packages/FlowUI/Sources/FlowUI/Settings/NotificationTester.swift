// NotificationTester — Settings › Notifications "Send test notification" through the real macOS channel.

import FlowServices
import Foundation

@MainActor
protocol NotificationTesting: AnyObject {
    /// Sends one notification; returns the line to show under the button.
    func sendTest() async -> String
}

#if canImport(UserNotifications)
    @MainActor
    final class NotificationTester: NotificationTesting {
        private let channel = MacNotificationChannel()

        func sendTest() async -> String {
            do {
                let receipt = try await channel.send(NotificationContent(
                    title: "Sereno", body: "This is a test notification from Settings."
                ))
                return receipt.delivered ? "Sent. It should appear now." : "The system accepted it but did not show it."
            } catch NotificationChannelError.denied {
                return "Notifications are off for Sereno. Turn them on in System Settings › Notifications › Sereno."
            } catch {
                return "Could not send: \(error.localizedDescription)"
            }
        }
    }
#else
    @MainActor
    final class NotificationTester: NotificationTesting {
        func sendTest() async -> String {
            "Notifications are not available on this platform."
        }
    }
#endif
