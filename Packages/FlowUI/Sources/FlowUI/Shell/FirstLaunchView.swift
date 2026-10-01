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
    /// System Settings › Energy (the legacy Energy Saver pane id, which current macOS maps to Energy / Battery;
    /// unverified on every hardware model).
    static let energy = "x-apple.systempreferences:com.apple.preference.energysaver"

    /// Opens `link` with `UIApplication.shared.open` in the app, SwiftUI's `openURL` elsewhere.
    @MainActor
    static func open(_ link: String, fallback: OpenURLAction) {
        guard let url = URL(string: link) else { return }
        #if canImport(UIKit)
            UIApplication.shared.open(url)
        #else
            fallback(url)
        #endif
    }
}

/// The HomeKit permission sheet (#33), shown while `RuntimeStatus.backendStates["homekit"] == .notAuthorized`.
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

/// "Your Mac is allowed to sleep" (#33; PRD §3 C5). Catalyst has no reliable API to read the sleep settings, so
/// the banner shows until "Don't show again" (`ui.sleepBannerDismissed`); the macOSBridge can refine it later.
struct SleepBanner: View {
    let evidence: String?
    let onDismissForever: () -> Void
    @Environment(\.openURL) private var openURL

    init(evidence: String? = nil, onDismissForever: @escaping () -> Void) {
        self.evidence = evidence
        self.onDismissForever = onDismissForever
    }

    /// Hidden once dismissed, and while keep-awake already holds the Mac awake (D-42).
    static func shouldShow(dismissed: Bool, status: HostStatus) -> Bool {
        !dismissed && !status.keepAwake
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            Image(systemName: "moon.zzz.fill")
                .foregroundStyle(DesignTokens.Colors.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Your Mac is allowed to sleep")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsMD, weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(evidence ?? "Flows only run while the Mac is awake. Prevent automatic sleep in Energy settings.")
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            Button("Open Energy settings") {
                SystemSettingsLink.open(SystemSettingsLink.energy, fallback: openURL)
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

#Preview("Sleep banner evidence") {
    SleepBanner(evidence: "Your Mac slept 02:14 → 07:03") {}
        .frame(width: 720)
}

#Preview("HomeKit permission") {
    FirstLaunchView {}
}

#Preview("Sleep banner") {
    SleepBanner {}
        .frame(width: DesignTokens.Metrics.minimumWindow.width)
}
