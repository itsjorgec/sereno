// Chip and ChipRow — tag and capability chips (DESIGN §8 list → chips; "Unmapped" warning variant).

import SwiftUI

public struct Chip: View {
    public enum Style: Sendable, Hashable {
        case neutral
        case accent
        case warning
    }

    private let text: String
    private let systemImage: String?
    private let style: Style
    private let onRemove: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme

    public init(_ text: String, systemImage: String? = nil, style: Style = .neutral, onRemove: (() -> Void)? = nil) {
        self.text = text
        self.systemImage = systemImage
        self.style = style
        self.onRemove = onRemove
    }

    private var foreground: Color {
        switch style {
        case .neutral: DesignTokens.Colors.textSecondary
        case .accent: DesignTokens.Colors.accent
        case .warning: DesignTokens.Colors.warning
        }
    }

    private var fill: Color {
        switch style {
        case .neutral: DesignTokens.Colors.surfaceRaised
        case .accent: DesignTokens.Colors.accentSoft(for: colorScheme)
        case .warning: DesignTokens.Colors.warningSoft
        }
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp1) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            Text(text).lineLimit(1)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsXS,
                            weight: DesignTokens.Typography.weightSemibold
                        ))
                        .opacity(0.7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(text)")
            }
        }
        .font(DesignTokens.Typography.subtitle)
        .foregroundStyle(foreground)
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(minHeight: 22)
        .background(fill, in: Capsule())
        .overlay(Capsule().strokeBorder(style == .neutral ? DesignTokens.Colors.border : .clear, lineWidth: 1))
        .accessibilityElement(children: onRemove == nil ? .combine : .contain)
        .accessibilityLabel(text)
    }
}

/// A small non-interactive label next to a name, e.g. "Built-in" (D-75): raised fill, secondary text, pill radius.
public struct BadgePill: View {
    /// `raised` is the D-75 look; `outlined` (no fill, `borderStrong` hairline) marks a state rather than a kind,
    /// e.g. "Disabled" on a Flows list row (D-179), so it never reads as a tag chip.
    public enum Style: Sendable, Hashable {
        case raised
        case outlined
    }

    private let text: String
    private let spoken: String
    private let style: Style

    /// `accessibilityLabel` is what VoiceOver reads ("Built-in table" by default, its first use).
    public init(_ text: String, accessibilityLabel: String = "Built-in table", style: Style = .raised) {
        self.text = text
        spoken = accessibilityLabel
        self.style = style
    }

    public var body: some View {
        Text(text)
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DesignTokens.Spacing.sp1)
            .background(
                style == .raised ? DesignTokens.Colors.surfaceRaised : .clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.pill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.pill).strokeBorder(
                    style == .outlined ? DesignTokens.Colors.borderStrong : .clear,
                    lineWidth: DesignTokens.Metrics.hairline
                )
            )
            .accessibilityLabel(spoken)
    }
}

/// A chip that toggles: accent when on, neutral when off; a keyboard-reachable button (D-62).
public struct ToggleChip: View {
    private let text: String
    private let isOn: Bool
    private let action: () -> Void

    public init(_ text: String, isOn: Bool, action: @escaping () -> Void) {
        self.text = text
        self.isOn = isOn
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Chip(text, style: isOn ? .accent : .neutral)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Wraps chips onto as many lines as needed.
public struct ChipRow<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        WrappingLayout(spacing: DesignTokens.Spacing.sp1) { content }
    }
}

/// A left-to-right flow layout that wraps to new lines.
struct WrappingLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return rows.size
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let arranged = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in arranged.origins.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified
            )
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (origins, CGSize(width: maxX, height: y + lineHeight))
    }
}

#Preview("Chips") {
    ControlPreviewPair {
        ChipRow {
            Chip("on_off")
            Chip("brightness", style: .accent)
            Chip("Unmapped", systemImage: "exclamationmark.triangle", style: .warning)
            Chip("kitchen", onRemove: {})
            ToggleChip("On / off", isOn: true) {}
        }
        .frame(width: 240)
    }
}
