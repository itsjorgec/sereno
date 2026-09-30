// AccentSwitch — accent track, white knob, never green (DESIGN §2.5, §13 "Controls"; D-29).

import SwiftUI

public struct AccentSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        SwitchBody(configuration: configuration)
    }

    private struct SwitchBody: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.isEnabled) private var isEnabled
        private let trackWidth: CGFloat = 34
        private let trackHeight: CGFloat = 20
        private let knobInset: CGFloat = 2

        var body: some View {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                configuration.label
                Button { configuration.isOn.toggle() } label: {
                    Capsule()
                        .fill(configuration.isOn ? DesignTokens.Colors.accent : DesignTokens.Colors.borderStrong)
                        .frame(width: trackWidth, height: trackHeight)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle()
                                .fill(DesignTokens.Colors.textOnAccent)
                                .frame(width: trackHeight - 2 * knobInset, height: trackHeight - 2 * knobInset)
                                .padding(knobInset)
                                .shadow(color: DesignTokens.Colors.textPrimary.opacity(0.3), radius: 1, y: 1)
                        }
                        .tokenAnimation(DesignTokens.Motion.fast, value: configuration.isOn)
                }
                .buttonStyle(.plain)
                .opacity(isEnabled ? 1 : 0.45)
                .accessibilityValue(configuration.isOn ? "On" : "Off")
                .accessibilityAddTraits(.isToggle)
            }
        }
    }
}

/// A labelled accent switch. The label is also the accessibility label.
public struct AccentSwitch: View {
    @Binding private var isOn: Bool
    private let label: String
    private let showsLabel: Bool

    public init(_ label: String, isOn: Binding<Bool>, showsLabel: Bool = false) {
        self.label = label
        _isOn = isOn
        self.showsLabel = showsLabel
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            if showsLabel {
                Text(label).font(DesignTokens.Typography.body)
            }
        }
        .toggleStyle(AccentSwitchStyle())
        .accessibilityLabel(label)
    }
}

#Preview("Switch") {
    struct Demo: View {
        @State private var on = true
        @State private var off = false
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                AccentSwitch("Enabled", isOn: $on, showsLabel: true)
                AccentSwitch("Disabled flow", isOn: $off, showsLabel: true)
                AccentSwitch("Locked", isOn: $on).disabled(true)
            }
        }
    }
    return ControlPreviewPair { Demo() }
}
