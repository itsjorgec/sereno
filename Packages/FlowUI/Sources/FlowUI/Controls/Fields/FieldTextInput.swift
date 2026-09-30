// FieldTextInput — the shared single-line input chrome of the field controls (mockup 02 `.inp`): 24 pt,
// `surfaceRaised`, `border` hairline, `accent` ring on focus, `warning`/`danger` ring when invalid.

import SwiftUI

struct FieldTextInput: View {
    @Binding var text: String
    var prompt: String = ""
    var accessibilityName: String
    var monospaced = false
    var alignment: TextAlignment = .leading
    var severity: FieldMessage.Severity?
    var axis: Axis = .horizontal
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var ring: Color {
        switch severity {
        case .error: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case nil: focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border
        }
    }

    var body: some View {
        TextField(prompt, text: $text, axis: axis)
            .textFieldStyle(.plain)
            .font(monospaced ? DesignTokens.Typography.template : DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .multilineTextAlignment(alignment)
            .lineLimit(axis == .vertical ? 1 ... 6 : 1 ... 1)
            .focused($focused)
            .onSubmit(onSubmit)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: 24)
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).strokeBorder(ring, lineWidth: 1))
            .background {
                if focused || severity != nil {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control + 2)
                        .fill(ringSoft)
                        .padding(-3)
                }
            }
            .accessibilityLabel(accessibilityName)
    }

    private var ringSoft: Color {
        switch severity {
        case .error: DesignTokens.Colors.dangerSoft
        case .warning: DesignTokens.Colors.warningSoft
        case nil: DesignTokens.Colors.accentSoft(for: colorScheme)
        }
    }
}
