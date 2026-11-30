// MacApprovalChannel — the `mac` approval channel over UserNotifications (ADR 0040 §4(a), D-148): a local notification
// in the `sereno.approval` category with Approve and Deny actions that need an unlocked Mac. At launch and on wake a
// pending question whose notification is still delivered (with its category registered) keeps it and its token; a
// dismissed one, or one whose custom-label category the launch dropped, is re-posted. The App registers the default
// categories at launch (`MacApprovalChannel.categories()`), and its notification delegate forwards a response to
// `AppRuntime.answerApproval(fromNotification:)` after `MacApprovalNotification.answer(…)` read it.
//
// The UserNotifications part is not exercised by `swift test` (`UNUserNotificationCenter.current()` needs an app
// bundle); the identifiers, the userInfo shape and the text are pure and tested.

import FlowEngine
import FlowStore
import Foundation

/// What the Mac notification carries and how a response is read back (pure, `Sendable`, testable).
public enum MacApprovalNotification {
    /// The category of every approval notification with the default labels. A question with its own labels gets
    /// ``categoryIdentifier(for:)``, a category of its own whose actions carry those titles.
    public static let categoryIdentifier = "sereno.approval"
    /// The Approve action's identifier.
    public static let approveAction = "approve"
    /// The Deny action's identifier (destructive).
    public static let denyAction = "deny"
    /// The `userInfo` key holding the one-time token; the only value the notification carries.
    public static let tokenKey = "sereno.approval.token"
    /// The prefix of every approval notification's request identifier (`sereno.approval.<approval id>`), so a
    /// re-post replaces the earlier notification and an update can remove it.
    public static let requestPrefix = "sereno.approval."

    /// The default labels, `Approve` / `Deny`.
    public static let defaultLabels = PendingApproval.Labels(approve: "Approve", deny: "Deny")

    /// `sereno.approval` for the default labels, else `sereno.approval.labels.<hex of the labels' SHA-256 prefix>`.
    public static func categoryIdentifier(for labels: PendingApproval.Labels) -> String {
        guard labels != defaultLabels else { return categoryIdentifier }
        let digest = ApprovalToken.hash(labels.approve + "\u{0}" + labels.deny).prefix(8).hexString
        return categoryIdentifier + ".labels." + digest
    }

    /// Whether `identifier` is an approval category (the App's delegate routes these to the runtime).
    public static func isApprovalCategory(_ identifier: String) -> Bool {
        identifier == categoryIdentifier || identifier.hasPrefix(categoryIdentifier + ".labels.")
    }

    /// The request identifier of the question `approvalID`.
    public static func requestIdentifier(for approvalID: UUID) -> String {
        requestPrefix + approvalID.uuidString
    }

    /// The approval id in a request identifier (`sereno.approval.<approval id>`), or `nil` for any other notification.
    /// A plain click on the banner carries no token; the id only says which run to show (D-148).
    public static func approvalID(fromRequestIdentifier identifier: String) -> UUID? {
        guard identifier.hasPrefix(requestPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(requestPrefix.count)))
    }

    /// The `userInfo` of a question: the token only.
    public static func userInfo(token: String) -> [String: String] {
        [tokenKey: token]
    }

    /// Reads a notification response: `nil` unless the category is an approval category, the action is Approve or
    /// Deny (a plain click on the banner opens the app and answers nothing), and the token is well formed.
    public static func answer(
        categoryIdentifier: String,
        actionIdentifier: String,
        userInfo: [AnyHashable: Any]
    ) -> MacApprovalAnswer? {
        guard isApprovalCategory(categoryIdentifier),
              let token = userInfo[tokenKey] as? String, ApprovalToken.isWellFormed(token)
        else { return nil }
        switch actionIdentifier {
        case approveAction: return MacApprovalAnswer(token: token, decision: .approved)
        case denyAction: return MacApprovalAnswer(token: token, decision: .denied)
        default: return nil
        }
    }
}

/// An Approve or Deny clicked on this Mac's notification, as the App hands it to
/// `AppRuntime.answerApproval(fromNotification:)`. The responder is always "This Mac".
public struct MacApprovalAnswer: Sendable, Hashable {
    public var token: String
    /// `approved` or `denied`.
    public var decision: ApprovalDecision.Outcome

    public init(token: String, decision: ApprovalDecision.Outcome) {
        self.token = token
        self.decision = decision
    }
}

#if canImport(UserNotifications)
    import UserNotifications

    /// Posts approval questions as local notifications and removes them once the question closes (D-148: "After an
    /// answer, a timeout or a cancel the notification is removed and nothing else is shown"). Re-posts at launch and
    /// on wake (ADR 0040 §4(a)). Stateless, hence `Sendable` without an escape hatch.
    public final class MacApprovalChannel: ApprovalChannel, Sendable {
        public let kind = ApprovalChannelRecord.Kind.mac
        public let repostsPendingQuestions = true
        private let wording: ApprovalWording

        public init(wording: ApprovalWording = ApprovalWording()) {
            self.wording = wording
        }

        /// The category for `labels`: Approve and Deny, both `authenticationRequired` (the Mac must be unlocked),
        /// Deny also `destructive`.
        public static func category(for labels: PendingApproval.Labels) -> UNNotificationCategory {
            UNNotificationCategory(
                identifier: MacApprovalNotification.categoryIdentifier(for: labels),
                actions: [
                    UNNotificationAction(
                        identifier: MacApprovalNotification.approveAction,
                        title: labels.approve,
                        options: [.authenticationRequired]
                    ),
                    UNNotificationAction(
                        identifier: MacApprovalNotification.denyAction,
                        title: labels.deny,
                        options: [.authenticationRequired, .destructive]
                    ),
                ],
                intentIdentifiers: [],
                options: []
            )
        }

        /// Every category the app registers at launch: Notify's `sereno.flow` and the default `sereno.approval`.
        /// `setNotificationCategories` replaces the whole set, so the App registers these together.
        public static func categories() -> Set<UNNotificationCategory> {
            [
                UNNotificationCategory(
                    identifier: MacNotificationChannel.categoryIdentifier, actions: [], intentIdentifiers: [],
                    options: []
                ),
                category(for: MacApprovalNotification.defaultLabels),
            ]
        }

        public func post(_ question: ApprovalQuestion) async throws -> JSONValue {
            let center = UNUserNotificationCenter.current()
            let granted = await (try? center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else {
                throw ApprovalChannelError("Notifications are not allowed for Sereno. Enable them in System Settings.")
            }
            let category = Self.category(for: question.labels)
            let existing = await center.notificationCategories()
            if !existing.contains(where: { $0.identifier == category.identifier }) {
                center.setNotificationCategories(existing.union([category]))
            }
            let content = UNMutableNotificationContent()
            content.title = ApprovalWording.macTitle(question)
            content.subtitle = ApprovalWording.macSubtitle(question)
            content.body = ApprovalWording.macBody(question, now: Date())
            content.categoryIdentifier = category.identifier
            content.userInfo = MacApprovalNotification.userInfo(token: question.token)
            content.sound = .default
            let identifier = MacApprovalNotification.requestIdentifier(for: question.approvalID)
            do {
                try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            } catch {
                throw ApprovalChannelError("The notification could not be shown.")
            }
            return ["notification_id": .string(identifier)]
        }

        /// Still in Notification Center with its buttons: a launch or wake keeps it (and its token) instead of
        /// re-posting. A question with its own labels has a category of its own, which the App's launch-time
        /// `setNotificationCategories` replaced; such a notification would show no Approve / Deny, so it counts as
        /// not showing and is re-posted (which registers its category again).
        public func isShowing(approvalID: UUID) async -> Bool {
            let identifier = MacApprovalNotification.requestIdentifier(for: approvalID)
            let center = UNUserNotificationCenter.current()
            guard let delivered = await center.deliveredNotifications()
                .first(where: { $0.request.identifier == identifier })
            else { return false }
            let category = delivered.request.content.categoryIdentifier
            return await center.notificationCategories().contains { $0.identifier == category }
        }

        public func update(_ message: ApprovalMessage, outcome _: ApprovalMessageOutcome) async throws {
            let identifier = MacApprovalNotification.requestIdentifier(for: message.approvalID)
            let center = UNUserNotificationCenter.current()
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
        }
    }
#endif
