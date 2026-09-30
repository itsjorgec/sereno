// JSONControls — minimal private-to-JSON controls following DESIGN §2.5 (text button, icon button, segmented).
// The orchestrator swaps these for the shared controls later.

import SwiftUI
#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

enum JSONClipboard {
    @MainActor
    static func copy(_ text: String) {
        #if canImport(UIKit)
            UIPasteboard.general.string = text
        #elseif canImport(AppKit)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

struct JSONTextButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsSM,
                weight: DesignTokens.Typography.weightMedium
            ))
            .foregroundStyle(DesignTokens.Colors.accent)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .fill(hovering || configuration.isPressed ? DesignTokens.Colors.surfaceHover : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct JSONIconButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .fill(hovering || configuration.isPressed ? DesignTokens.Colors.surfaceHover : .clear)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct JSONTextButton: View {
    let title: String
    var accessibilityLabel: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title) }
            .buttonStyle(JSONTextButtonStyle())
            .accessibilityLabel(accessibilityLabel ?? title)
    }
}

struct JSONIconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: systemName) }
            .buttonStyle(JSONIconButtonStyle())
            .accessibilityLabel(label)
            .help(label)
    }
}

struct JSONSegmented<Option: Hashable>: View {
    let options: [Option]
    let title: (Option) -> String
    @Binding var selection: Option
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(title(option))
                        .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM))
                        .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
                        .padding(.horizontal, DesignTokens.Spacing.sp3)
                        .frame(minHeight: 22)
                        .background(selected ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
        )
    }
}
