// MacNotificationChannel — the `macos` channel over UNUserNotificationCenter (PRD §7.2 A7, §13; ADR 0026 §4).
//
// Not exercised by `swift test`: `UNUserNotificationCenter.current()` needs an app bundle, so the package's
// tests use `RecordingNotificationChannel`. It is compiled into the Catalyst app and verified there.

import Foundation

/// Why a channel could not deliver at all (PRD §7.2 A7 error `notifications_denied`; ADR 0026 §4).
public enum NotificationChannelError: Error, Sendable, Hashable {
    /// The user has not allowed notifications for Sereno (System Settings → Notifications).
    case denied
}

#if canImport(UserNotifications)
    import UserNotifications

    /// Delivers local notifications through the system notification centre.
    ///
    /// Authorization is requested (`.alert`, `.sound`) on the first `send`; the system remembers the answer, so
    /// later calls return at once. A denial throws ``NotificationChannelError/denied``. One category,
    /// ``categoryIdentifier``, is registered with no actions, so action buttons (Phase 2, PRD §13) only need to
    /// add actions to it. Stateless, hence `Sendable` without an escape hatch.
    public final class MacNotificationChannel: NotificationChannel, Sendable {
        /// The category every notification carries (PRD §13 "categories registered for future action buttons").
        public static let categoryIdentifier = "sereno.flow"

        public let id = "macos"

        public init() {}

        public func send(_ content: NotificationContent) async throws -> NotificationReceipt {
            let center = UNUserNotificationCenter.current()
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted else { throw NotificationChannelError.denied }
            center.setNotificationCategories([
                UNNotificationCategory(
                    identifier: Self.categoryIdentifier,
                    actions: [],
                    intentIdentifiers: [],
                    options: []
                ),
            ])
            let identifier = UUID().uuidString
            let request = UNNotificationRequest(
                identifier: identifier,
                content: Self.makeContent(content),
                trigger: nil
            )
            try await center.add(request)
            return NotificationReceipt(delivered: true, notificationID: identifier)
        }

        /// `default` → the system sound, `none` → silent, anything else → a named sound (PRD §7.2 A7 `sound`).
        static func makeContent(_ content: NotificationContent) -> UNMutableNotificationContent {
            let result = UNMutableNotificationContent()
            result.title = content.title
            result.body = content.body
            result.categoryIdentifier = categoryIdentifier
            switch content.sound {
            case "default": result.sound = .default
            case "none": result.sound = nil
            default: result.sound = UNNotificationSound(named: UNNotificationSoundName(content.sound))
            }
            return result
        }
    }
#endif
