// NotificationChannel — the PRD §13 channel abstraction the Notify action sends through (ADR 0026 §4).

import Foundation

/// What a channel returns after a delivery attempt (PRD §7.2 A7 "Emits").
public struct NotificationReceipt: Sendable, Hashable {
    public var delivered: Bool
    public var notificationID: String

    public init(delivered: Bool, notificationID: String) {
        self.delivered = delivered
        self.notificationID = notificationID
    }
}

/// A rendered notification, ready to deliver. Values here are already free of credential placeholders
/// (`NotifyExecutor` refuses them, ADR 0026 §4).
public struct NotificationContent: Sendable, Hashable {
    public var title: String
    public var body: String
    /// `default`, `none`, or a sound name.
    public var sound: String
    /// Groups notifications in Notification Center (`"<flow slug>.<action slug>"`); `nil` leaves them ungrouped.
    public var threadIdentifier: String?
    /// The Flow's home name, set only when more than one home exists (ADR 0041 open question 6); the Mac channel
    /// shows it as the subtitle. Never sent off the Mac.
    public var subtitle: String?

    public init(
        title: String, body: String, sound: String = "default", threadIdentifier: String? = nil,
        subtitle: String? = nil
    ) {
        self.title = title
        self.body = body
        self.sound = sound
        self.threadIdentifier = threadIdentifier
        self.subtitle = subtitle
    }
}

/// Why a channel could not deliver at all (PRD §7.2 A7 error `notifications_denied`; ADR 0026 §4).
public enum NotificationChannelError: Error, Sendable, Hashable {
    /// The user has not allowed notifications for Sereno (System Settings → Notifications).
    case denied
}

/// Whether the user has allowed a channel to show notifications (Settings › Notifications, DESIGN §10;
/// PLAN slice-5 open item: ask at runtime start, not inside the first Notify run).
public enum NotificationAuthorization: String, Sendable, Hashable, Comparable {
    /// Recover in System Settings › Notifications › Sereno.
    case denied
    /// The system has not asked yet; `requestAuthorization()` shows the prompt.
    case notDetermined = "not_determined"
    case authorized

    /// `denied` < `notDetermined` < `authorized`, so `min` over channels is the most restrictive.
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .denied: 0
        case .notDetermined: 1
        case .authorized: 2
        }
    }
}

/// A delivery channel (PRD §13): `macos` in MVP; `push` and `ios_companion` later.
public protocol NotificationChannel: Sendable {
    /// The channel id as it appears in the Notify config and the emitted event (`macos`).
    var id: String { get }
    /// Delivers one notification. Throws when the channel cannot deliver at all (e.g. `notifications_denied`);
    /// returns `delivered: false` when the system accepted the request but did not show it.
    func send(_ content: NotificationContent) async throws -> NotificationReceipt
    /// The current permission, without prompting. Channels that need no permission return `.authorized`.
    func authorization() async -> NotificationAuthorization
    /// Shows the system prompt when the permission is undetermined and returns the outcome; never blocks a
    /// run — the runtime calls it at start and Settings › Notifications calls it on demand.
    func requestAuthorization() async -> NotificationAuthorization
}

public extension NotificationChannel {
    func authorization() async -> NotificationAuthorization {
        .authorized
    }

    func requestAuthorization() async -> NotificationAuthorization {
        .authorized
    }
}

/// A channel that records what it was asked to send — for tests and "Test this action" (D-20: the test
/// result shows what would have been shown).
public actor RecordingNotificationChannel: NotificationChannel {
    public nonisolated let id: String
    public private(set) var sent: [NotificationContent] = []
    private var counter = 0

    public init(id: String = "macos") {
        self.id = id
    }

    public func send(_ content: NotificationContent) -> NotificationReceipt {
        sent.append(content)
        counter += 1
        return NotificationReceipt(delivered: true, notificationID: "recording-\(counter)")
    }
}
