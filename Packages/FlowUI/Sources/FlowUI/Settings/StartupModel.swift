// StartupModel — Settings › General "Startup", "Power" and "Security" rows over the HostServices seam (ADR 0028 §1,
// §2, §5; ADR 0038 §3; D-40, D-42, D-133). UIKit-free: it only reads `AppModel.hostStatus` and forwards to
// `hostServices`.

import Foundation
import Observation

@MainActor
@Observable
final class StartupModel {
    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let timeZone: TimeZone

    /// The last `setLoginItem` failure, shown under the row until the next attempt succeeds.
    var loginItemMessage: String?

    init(app: AppModel, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
        self.app = app
        self.locale = locale
        self.timeZone = timeZone
    }

    var status: HostStatus {
        app.hostStatus
    }

    // MARK: - Availability

    var loginItemAvailable: Bool {
        status.loginItem != .unsupported
    }

    var menuBarAvailable: Bool {
        status.bridgeLoaded
    }

    /// D-40: the Dock icon can only be hidden while the menu-bar item keeps Sereno reachable.
    var showInDockEnabled: Bool {
        status.menuBarMode
    }

    var keepAwakeAvailable: Bool {
        status.keepAwakeAvailable
    }

    var loginItemNote: String? {
        switch status.loginItem {
        case .requiresApproval: "Approve Sereno in System Settings › General › Login Items."
        case .notFound:
            "macOS can’t find this copy of Sereno at its registered path. "
                + "Turn it off and on again after moving the app."
        case .unsupported: "Not available in this build."
        case .enabled, .notRegistered: nil
        }
    }

    // MARK: - Security (ADR 0038 §3, D-133)

    static let sensitiveNote = "Asks for Touch ID, or your password, before a Flow that controls a lock, garage door "
        + "or security system is enabled, before webhooks are accepted from the network, before an export and "
        + "before a credential is deleted."
    static let sensitiveUnavailableNote = "This Mac cannot confirm with Touch ID or a password. Sensitive actions "
        + "ask the usual confirmation only."

    /// The "Confirm sensitive actions with Touch ID" switch shows only when the Mac can evaluate the policy.
    var showsSensitiveSwitch: Bool {
        status.sensitiveConfirmation != .unavailable
    }

    var sensitiveConfirmationOn: Bool {
        status.sensitiveConfirmation == .on
    }

    /// The note under the switch, or the one line that stands in for it.
    var sensitiveNote: String {
        showsSensitiveSwitch ? Self.sensitiveNote : Self.sensitiveUnavailableNote
    }

    /// The switch: turning it on applies at once; turning it off asks for Touch ID first (ADR 0038 §2 rule 5), and a
    /// refusal leaves it on.
    func setConfirmSensitiveActions(_ on: Bool) async {
        if !on, await !app.confirmSensitive(SensitiveReason.turnOff) {
            return
        }
        app.hostServices.setConfirmSensitiveActions(on)
    }

    // MARK: - Actions

    func refresh() {
        app.hostServices.refreshLoginItem()
        app.hostServices.refreshSensitiveConfirmation()
    }

    func setLoginItem(_ on: Bool) {
        do {
            try app.hostServices.setLoginItem(on)
            loginItemMessage = nil
        } catch {
            loginItemMessage = error.localizedDescription
        }
    }

    func openLoginItems() {
        app.hostServices.openLoginItemsSettings()
    }

    func setMenuBarMode(_ on: Bool) {
        app.hostServices.setMenuBarMode(on)
    }

    func setShowInDock(_ visible: Bool) {
        app.hostServices.setShowInDock(visible)
    }

    func setKeepAwake(_ on: Bool) {
        app.hostServices.setKeepAwake(on)
    }

    // MARK: - Sleep evidence

    /// "Your Mac slept 02:14 → 07:03" or "Your Mac went to sleep at 02:14"; nil without a recorded sleep.
    var sleepEvidence: String? {
        Self.sleepEvidence(for: status, locale: locale, timeZone: timeZone)
    }

    /// The banner's evidence line (D-42) for `status`; `nil` without a recorded sleep. The shell calls this directly.
    static func sleepEvidence(
        for status: HostStatus, locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard let sleep = status.lastSleep else { return nil }
        let start = format(sleep, withDate: false, locale: locale, timeZone: timeZone)
        guard let wake = status.lastWake else { return "Your Mac went to sleep at \(start)" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameDay = calendar.isDate(sleep, inSameDayAs: wake)
        let from = format(sleep, withDate: !sameDay, locale: locale, timeZone: timeZone)
        let to = format(wake, withDate: !sameDay, locale: locale, timeZone: timeZone)
        return "Your Mac slept \(from) → \(to)"
    }

    /// Settings › General's one-sentence reading of the active power source's sleep timer (D-61); `nil` without a
    /// policy.
    var sleepPolicyLine: String? {
        Self.sleepPolicyLine(for: status.sleepPolicy)
    }

    static func sleepPolicyLine(for policy: SleepPolicy?) -> String? {
        guard let policy else { return nil }
        let source = policy.source.phrase.map { " \($0)" } ?? ""
        if policy.sleepDisabled {
            return "Energy settings: sleep is disabled on this Mac."
        }
        if policy.sleepMinutes == 0 {
            return "Energy settings: this Mac never sleeps automatically\(source)."
        }
        return "Energy settings: this Mac sleeps after \(policy.sleepMinutes) min idle\(source)."
    }

    private static func format(_ date: Date, withDate: Bool, locale: Locale, timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(
            date: withDate ? .abbreviated : .omitted, time: .shortened, locale: locale, timeZone: timeZone
        )
        style.calendar = Calendar(identifier: .gregorian)
        return date.formatted(style)
    }
}
