// SegmentedControl and UnderlineTabs (DESIGN §2.5, D-29).

import SwiftUI

/// Hairline-bordered group; the selected segment is `accentSoft` with `accent` text (Tree/Raw, Succeed/Fail).
public struct SegmentedControl<Value: Hashable & Sendable>: View {
    @Binding private var selection: Value
    private let options: [Value]
    private let title: (Value) -> String
    private let accessibilityName: String
    private let density: ControlDensity

    public init(
        selection: Binding<Value>, options: [Value], accessibilityLabel: String,
        density: ControlDensity = .regular, title: @escaping (Value) -> String
    ) {
        _selection = selection
        self.options = options
        self.title = title
        accessibilityName = accessibilityLabel
        self.density = density
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if index > 0 {
                    DesignTokens.Colors.border.frame(width: 1)
                }
                SegmentButton(title: title(option), isSelected: option == selection, density: density) {
                    selection = option
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}

private struct SegmentButton: View {
    let title: String
    let isSelected: Bool
    let density: ControlDensity
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(DesignTokens.Typography.ui(
                    DesignTokens.Typography.fsMD,
                    weight: isSelected ? DesignTokens.Typography.weightMedium : DesignTokens.Typography.weightRegular
                ))
                .foregroundStyle(isSelected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, DesignTokens.Spacing.sp3)
                .frame(maxWidth: .infinity, minHeight: density.height)
                .background {
                    if isSelected {
                        AccentSoftFill()
                    } else if hovering {
                        DesignTokens.Colors.surfaceHover
                    } else {
                        DesignTokens.Colors.surfaceRaised
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Underline tabs (Input/Output/Error): a 2 pt `accent` underline marks the selected tab.
public struct UnderlineTabs<Value: Hashable & Sendable>: View {
    @Binding private var selection: Value
    private let tabs: [Value]
    private let title: (Value) -> String
    private let accessibilityName: String

    public init(
        selection: Binding<Value>, tabs: [Value], accessibilityLabel: String, title: @escaping (Value) -> String
    ) {
        _selection = selection
        self.tabs = tabs
        self.title = title
        accessibilityName = accessibilityLabel
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp4) {
            ForEach(Array(tabs.enumerated()), id: \.offset) { _, tab in
                let isSelected = tab == selection
                Button { selection = tab } label: {
                    Text(title(tab))
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsMD,
                            weight: isSelected ? DesignTokens.Typography.weightMedium : DesignTokens.Typography
                                .weightRegular
                        ))
                        .foregroundStyle(isSelected ? DesignTokens.Colors.textPrimary : DesignTokens.Colors
                            .textSecondary)
                        .padding(.vertical, DesignTokens.Spacing.sp1)
                        .overlay(alignment: .bottom) {
                            (isSelected ? DesignTokens.Colors.accent : .clear)
                                .frame(height: DesignTokens.Metrics.edgeWidth)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(tab))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityName)
    }
}

#Preview("Segmented and tabs") {
    struct Demo: View {
        @State private var mode = "Tree"
        @State private var tab = "Input"
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
                SegmentedControl(selection: $mode, options: ["Tree", "Raw"], accessibilityLabel: "View mode") { $0 }
                SegmentedControl(
                    selection: $mode, options: ["Tree", "Raw"], accessibilityLabel: "View mode", density: .dense
                ) { $0 }
                UnderlineTabs(selection: $tab, tabs: ["Input", "Output", "Error"], accessibilityLabel: "Event") { $0 }
            }
        }
    }
    return ControlPreviewPair { Demo() }
}
