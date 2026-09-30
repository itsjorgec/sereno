// ShellStyle — the shell's minimal button, switch and chip styles after DESIGN §2.5 (D-29), plus the few DESIGN
// values the token table does not carry yet. Task 6.3's shared controls replace these when it merges.

import SwiftUI

/// DESIGN values used by the shell that `DesignTokens` does not name (yet). Every one cites its source.
enum ShellMetrics {
    /// DESIGN §5 "⌘K palette (560 pt wide, top at 16% of window height)".
    static let paletteWidth: CGFloat = 560
    static let paletteTopFraction: CGFloat = 0.16
    /// PLAN 6.1 / ContentView: minimum window 900×600.
    static let minimumWindow = CGSize(width: 900, height: 600)
    /// DESIGN §2.5: buttons are 22 pt tall inside dense panels (28 pt in toolbars is `row.h`).
    static let denseControlHeight: CGFloat = 22
    /// Mockup 04 `.status-dot` / `.hk-pill .dot`: a small dot, 2 × `sp.1`.
    static let dotSize = DesignTokens.Spacing.sp2
    /// Hairline width for borders and separators.
    static let hairline: CGFloat = 1
}

/// Button kinds of DESIGN §2.5: primary, secondary, text, icon.
enum ShellButtonKind {
    case primary
    case secondary
    case text
    case icon
}

/// DESIGN §2.5 buttons; never the platform's default push-button chrome (D-29).
struct ShellButtonStyle: ButtonStyle {
    var kind: ShellButtonKind = .secondary
    var dense = false

    func makeBody(configuration: Configuration) -> some View {
        ShellButtonBody(configuration: configuration, kind: kind, dense: dense)
    }
}

private struct ShellButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: ShellButtonKind
    let dense: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var height: CGFloat {
        dense ? ShellMetrics.denseControlHeight : DesignTokens.Metrics.rowHeight
    }

    var body: some View {
        configuration.label
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightMedium
            ))
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .icon ? 0 : DesignTokens.Spacing.sp3)
            .frame(minWidth: kind == .icon ? height : nil, minHeight: height, maxHeight: height)
            .background(background, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(DesignTokens.Colors.border, lineWidth: ShellMetrics.hairline)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .onHover { hovering = $0 }
            .tokenAnimation(DesignTokens.Motion.fast, value: hovering)
    }

    private var foreground: Color {
        switch kind {
        case .primary: DesignTokens.Colors.textOnAccent
        case .secondary: DesignTokens.Colors.textPrimary
        case .text: DesignTokens.Colors.accent
        case .icon: hovering ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
        }
    }

    private var background: Color {
        switch kind {
        case .primary:
            DesignTokens.Colors.accent.opacity(configuration.isPressed ? 0.85 : 1)
        case .secondary:
            configuration.isPressed ? DesignTokens.Colors.surfaceActive
                : hovering ? DesignTokens.Colors.surfaceHover : DesignTokens.Colors.surfaceRaised
        case .text, .icon:
            configuration.isPressed ? DesignTokens.Colors.surfaceActive
                : hovering ? DesignTokens.Colors.surfaceHover : .clear
        }
    }
}

extension ButtonStyle where Self == ShellButtonStyle {
    static func shell(_ kind: ShellButtonKind, dense: Bool = false) -> ShellButtonStyle {
        ShellButtonStyle(kind: kind, dense: dense)
    }
}

/// DESIGN §2.5 / §10: switches use the accent track with a white knob, never green. Pass an empty label to show
/// the switch alone (custom styles ignore `labelsHidden()`).
struct ShellSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let width = DesignTokens.Spacing.sp7
        let height = DesignTokens.Spacing.sp5
        let knob = height - 2 * ShellMetrics.hairline * 2
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                configuration.label
                Capsule()
                    .fill(configuration.isOn ? DesignTokens.Colors.accent : DesignTokens.Colors.borderStrong)
                    .frame(width: width, height: height)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle()
                            .fill(DesignTokens.Colors.textOnAccent)
                            .frame(width: knob, height: knob)
                            .padding(ShellMetrics.hairline * 2)
                            .tokenShadow(.node)
                    }
                    .tokenAnimation(DesignTokens.Motion.fast, value: configuration.isOn)
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// A tag chip (mockup 04 `.chip`).
struct ShellChip: View {
    let text: String
    var selected = false

    var body: some View {
        Text(text)
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
            .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
            .padding(.horizontal, DesignTokens.Spacing.sp1 + ShellMetrics.hairline * 2)
            .padding(.vertical, ShellMetrics.hairline)
            .background(DesignTokens.Colors.surfaceHover, in: Capsule())
    }
}

/// A 1 pt `border` separator.
struct ShellHairline: View {
    var axis: Axis = .horizontal

    var body: some View {
        Rectangle()
            .fill(DesignTokens.Colors.border)
            .frame(
                width: axis == .vertical ? ShellMetrics.hairline : nil,
                height: axis == .horizontal ? ShellMetrics.hairline : nil
            )
    }
}

#Preview("Shell controls") {
    @Previewable @State var isOn = true
    VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
        HStack {
            Button("Run") {}.buttonStyle(.shell(.primary))
            Button("Test") {}.buttonStyle(.shell(.secondary))
            Button("Copy JSON") {}.buttonStyle(.shell(.text, dense: true))
            Button {} label: { Image(systemName: "plus") }.buttonStyle(.shell(.icon))
        }
        Toggle("Enabled", isOn: $isOn).toggleStyle(ShellSwitchStyle())
        HStack { ShellChip(text: "lights")
            ShellChip(text: "night", selected: true)
        }
        ShellHairline()
    }
    .padding(DesignTokens.Spacing.sp6)
    .background(DesignTokens.Colors.surface)
}
