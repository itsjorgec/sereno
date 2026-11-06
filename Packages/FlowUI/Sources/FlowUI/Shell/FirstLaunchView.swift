// FirstLaunchView — first-launch guidance (DESIGN §10 "First launch", #33; PRD §3 C4, C5): the HomeKit permission
// sheet with its recovery path when access was denied, and the "Your Mac is allowed to sleep" banner.

import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// Deep links into System Settings.
enum SystemSettingsLink {
    /// System Settings › Privacy & Security › HomeKit.
    static let homeKitPrivacy = "x-apple.systempreferences:com.apple.preference.security?Privacy_HomeKit"
    /// System Settings › Battery (macOS 26). One ExtensionKit pane, `com.apple.Battery-Settings.extension`
    /// (`PowerPreferences.appex`), serves both: it shows "Battery" on a Mac with a battery and "Energy" on a desktop
    /// (its sidebar predicate is `powersource.battery`). The legacy `com.apple.preference.energysaver` id no longer
    /// routes. Verified by `open` on a Mac14,10 (front window "Battery").
    static let energy = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
    /// Desktop fallback if the Battery id is ever refused.
    static let energySaver = "x-apple.systempreferences:com.apple.Energy-Saver-Settings.extension"
    /// The System Settings app itself, the last resort.
    static let settingsApp = "x-apple.systempreferences:"
    /// Tried in order for the "Open Energy settings" button.
    static let energyChain = [energy, energySaver, settingsApp]

    /// Opens `link` with `UIApplication.shared.open` in the app, SwiftUI's `openURL` elsewhere.
    @MainActor
    static func open(_ link: String, fallback: OpenURLAction) {
        open([link], fallback: fallback)
    }

    /// Tries `links` in order and stops at the first the system accepts.
    @MainActor
    static func open(_ links: [String], fallback: OpenURLAction) {
        #if canImport(UIKit)
            Task { @MainActor in
                _ = await firstOpened(links) { await UIApplication.shared.open($0) }
            }
        #else
            if let url = links.lazy.compactMap({ URL(string: $0) }).first {
                fallback(url)
            }
        #endif
    }

    /// The first link whose URL `opener` reports as opened, trying them in order; nil if none did.
    @MainActor
    static func firstOpened(_ links: [String], using opener: (URL) async -> Bool) async -> String? {
        for link in links {
            if let url = URL(string: link), await opener(url) {
                return link
            }
        }
        return nil
    }
}

/// The HomeKit permission sheet (#33), shown while `RuntimeStatus.backendStates["homekit"] == .notAuthorized`
/// (`HomeKitHealthSummary.needsHomeKitPermission`). The hub keeps that state after the refused connect throws
/// (`DeviceHub.state(afterFailedConnect:reported:)`), and the sheet closes by itself once the state moves on.
public struct FirstLaunchView: View {
    let onDismiss: () -> Void
    @Environment(\.openURL) private var openURL

    public init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            HStack(spacing: DesignTokens.Spacing.sp3) {
                Image(systemName: "house.fill")
                    .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXL * 1.5))
                    .foregroundStyle(DesignTokens.Colors.warning)
                    .accessibilityHidden(true)
                Text("Sereno can’t reach your Home")
                    .font(DesignTokens.Typography.panelTitle)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            Text(
                """
                Sereno needs HomeKit access to read your devices and run Flows that control them. Access was \
                denied, so device triggers and Device Actions will not work until you allow it.
                """
            )
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                Text("To allow access")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsSM, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text("Open System Settings › Privacy & Security › HomeKit, turn on Sereno, then return here.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer()
                Button("Not now", action: onDismiss)
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Open System Settings") {
                    SystemSettingsLink.open(SystemSettingsLink.homeKitPrivacy, fallback: openURL)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.sp6)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surface)
    }
}

/// The sleep banner (#33; PRD §3 C5) states what the Mac will actually do (D-61): the macOSBridge reads the active
/// power source's sleep timer into `HostStatus.sleepPolicy`; the banner hides when idle sleep is prevented on that
/// source and returns when the source flips to one that sleeps (a laptop unplugged). Without a policy (no bridge,
/// IOKit refused) it falls back to "Your Mac is allowed to sleep" until "Don't show again" (`ui.sleepBannerDismissed`).
struct SleepBanner: View {
    let policy: SleepPolicy?
    let evidence: String?
    let onDismissForever: () -> Void
    @Environment(\.openURL) private var openURL

    init(policy: SleepPolicy? = nil, evidence: String? = nil, onDismissForever: @escaping () -> Void) {
        self.policy = policy
        self.evidence = evidence
        self.onDismissForever = onDismissForever
    }

    /// Hidden once dismissed, while keep-awake already holds the Mac awake (D-42), and while the active power
    /// source's settings prevent idle sleep (D-61).
    static func shouldShow(dismissed: Bool, status: HostStatus) -> Bool {
        !dismissed && !status.keepAwake && status.sleepPolicy?.idleSleepPrevented != true
    }

    static let fallbackTitle = "Your Mac is allowed to sleep"
    static let fallbackSubtitle = "Flows only run while the Mac is awake. Prevent automatic sleep in Energy settings."

    /// "Your Mac sleeps after 10 min on battery" with a policy that sleeps; the 7c title otherwise.
    static func title(for policy: SleepPolicy?) -> String {
        guard let policy, !policy.idleSleepPrevented else { return fallbackTitle }
        let after = "Your Mac sleeps after \(policy.sleepMinutes) min"
        guard let phrase = policy.source.phrase else { return after }
        return "\(after) \(phrase)"
    }

    /// The sleep/wake evidence line when there is one, else the advice line.
    static func subtitle(evidence: String?) -> String {
        evidence ?? fallbackSubtitle
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            Image(systemName: "moon.zzz.fill")
                .foregroundStyle(DesignTokens.Colors.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.title(for: policy))
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(Self.subtitle(evidence: evidence))
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            Button("Open Energy settings") {
                SystemSettingsLink.open(SystemSettingsLink.energyChain, fallback: openURL)
            }
            .buttonStyle(SecondaryButtonStyle(density: .dense))
            Button("Don’t show again", action: onDismissForever)
                .buttonStyle(TextButtonStyle(density: .dense))
        }
        .padding(.horizontal, DesignTokens.Spacing.sp4)
        .padding(.vertical, DesignTokens.Spacing.sp2)
        .background(DesignTokens.Colors.warningSoft)
        .overlay(alignment: .bottom) { ShellHairline() }
        .accessibilityElement(children: .contain)
    }
}

extension PowerSource {
    /// "on battery", "on power adapter", "on UPS power"; `nil` when the source is unknown.
    var phrase: String? {
        switch self {
        case .ac: "on power adapter"
        case .battery: "on battery"
        case .ups: "on UPS power"
        case .unknown: nil
        }
    }
}

#Preview("Sleep banner evidence") {
    SleepBanner(
        policy: SleepPolicy(source: .battery, sleepMinutes: 10), evidence: "Your Mac slept 02:14 → 07:03"
    ) {}
        .frame(width: 720)
}

#Preview("HomeKit permission") {
    FirstLaunchView {}
}

#Preview("Sleep banner") {
    SleepBanner {}
        .frame(width: DesignTokens.Metrics.minimumWindow.width)
}
