// SettingsParts — small building blocks shared by the panes.

import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            SectionHeader(title)
            content()
        }
        .padding(.bottom, DesignTokens.Spacing.sp4)
    }
}

/// A caption under a row group; `tone` picks the colour.
struct SettingsNote: View {
    enum Tone { case plain, warning, danger, success }

    let text: String
    var tone: Tone = .plain

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2)
    }

    private var color: Color {
        switch tone {
        case .plain: DesignTokens.Colors.textSecondary
        case .warning: DesignTokens.Colors.warning
        case .danger: DesignTokens.Colors.danger
        case .success: DesignTokens.Colors.success
        }
    }
}

/// A row for something that arrives in slice 7: dimmed, not interactive.
struct ComingSoonRow: View {
    let label: String
    let detail: String

    var body: some View {
        LabeledRow(label) {
            Text(detail)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .opacity(0.7)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Not available yet")
    }
}

struct PaneScaffold<Content: View, Trailing: View>: View {
    let title: String
    /// Ends the title row (Approval channels' "Show me how" menu, D-146).
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.sp2) {
                    Text(title)
                        .font(DesignTokens.Typography.flowTitle)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Spacer(minLength: 0)
                    trailing()
                }
                .padding(.bottom, DesignTokens.Spacing.sp2)
                content()
            }
            .padding(DesignTokens.Spacing.sp6)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DesignTokens.Colors.surface)
    }
}

extension PaneScaffold where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

enum SettingsLinks {
    static let homeKit = "x-apple.systempreferences:com.apple.preference.security?Privacy_HomeKit"
    static let notifications = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
    static let location = "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
}

/// A button that opens a System Settings URL.
struct OpenSystemSettingsButton: View {
    let title: String
    let link: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(title) {
            SystemSettingsLink.open(link, fallback: openURL)
        }
        .buttonStyle(SecondaryButtonStyle())
    }
}
