// MacNotificationChannel — the `macos` channel over UNUserNotificationCenter (PRD §7.2 A7, §13; ADR 0026 §4).
//
// Not exercised by `swift test`: `UNUserNotificationCenter.current()` needs an app bundle, so the package's
// tests use `RecordingNotificationChannel`. It is compiled into the Catalyst app and verified there.

import Foundation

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

        public func authorization() async -> NotificationAuthorization {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return Self.authorization(from: settings.authorizationStatus)
        }

        /// Prompts when undetermined (the runtime does this at start when a Flow has a Notify action, so no run
        /// waits on the dialog; PLAN slice-5 open item), otherwise reports the stored answer.
        public func requestAuthorization() async -> NotificationAuthorization {
            let center = UNUserNotificationCenter.current()
            let current = await center.notificationSettings().authorizationStatus
            guard current == .notDetermined else { return Self.authorization(from: current) }
            let granted = await (try? center.requestAuthorization(options: [.alert, .sound])) ?? false
            return granted ? .authorized : .denied
        }

        static func authorization(from status: UNAuthorizationStatus) -> NotificationAuthorization {
            switch status {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized, .provisional, .ephemeral: .authorized
            @unknown default: .denied
            }
        }

        public func send(_ content: NotificationContent) async throws -> NotificationReceipt {
            let center = UNUserNotificationCenter.current()
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            guard granted else { throw NotificationChannelError.denied }
            // Merged into the registered set: `setNotificationCategories` replaces it, and the approval categories
            // (`sereno.approval…`, ADR 0040 §4(a)) must survive a Notify.
            let existing = await center.notificationCategories()
            if !existing.contains(where: { $0.identifier == Self.categoryIdentifier }) {
                center.setNotificationCategories(existing.union([
                    UNNotificationCategory(
                        identifier: Self.categoryIdentifier,
                        actions: [],
                        intentIdentifiers: [],
                        options: []
                    ),
                ]))
            }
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
            if let subtitle = content.subtitle {
                result.subtitle = subtitle
            }
            result.categoryIdentifier = categoryIdentifier
            if let thread = content.threadIdentifier {
                result.threadIdentifier = thread
            }
            switch content.sound {
            case "default": result.sound = .default
            case "none": result.sound = nil
            default: result.sound = UNNotificationSound(named: UNNotificationSoundName(content.sound))
            }
            return result
        }
    }
#endif
