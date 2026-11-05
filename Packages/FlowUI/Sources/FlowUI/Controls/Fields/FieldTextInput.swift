// FieldTextInput — the shared single-line input chrome of the field controls (mockup 02 `.inp`): 24 pt,
// `surfaceRaised`, `border` hairline, `accent` ring on focus, `warning`/`danger` ring when invalid. Inside a
// container that sets `.escapeAction` a single-line input is an `EscapeAwareTextField`, so one ⎋ runs that action
// while the field is focused (a focused SwiftUI `TextField` on Catalyst spends the first ⎋ on ending editing), and
// ↩ runs the field's own `onSubmit`, else the container's `.submitAction`.

import SwiftUI

struct FieldTextInput: View {
    @Binding var text: String
    var prompt: String = ""
    var accessibilityName: String
    var monospaced = false
    var alignment: TextAlignment = .leading
    var severity: FieldMessage.Severity?
    var axis: Axis = .horizontal
    /// ↩ in the field; nil leaves ↩ to the container (its `.submitAction`, or the SwiftUI default).
    var onSubmit: (@MainActor () -> Void)?
    @FocusState private var focusState: Bool
    @State private var editing = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.escapeAction) private var escapeAction
    @Environment(\.submitAction) private var submitAction

    private var focused: Bool {
        focusState || editing
    }

    private var ring: Color {
        switch severity {
        case .error: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case nil: focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border
        }
    }

    var body: some View {
        input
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
    }

    @ViewBuilder
    private var input: some View {
        if let escapeAction, axis == .horizontal {
            EscapeAwareTextField(
                placeholder: prompt,
                text: $text,
                fontSize: monospaced ? DesignTokens.Typography.fsMD - 1 : DesignTokens.Typography.fsMD,
                monospaced: monospaced,
                alignment: alignment,
                accessibilityName: accessibilityName,
                focused: $editing,
                onEscape: { escapeAction() },
                onSubmit: { FieldSubmit.resolve(own: onSubmit, container: submitAction)?() }
            )
        } else {
            TextField(prompt, text: $text, axis: axis)
                .textFieldStyle(.plain)
                .font(monospaced ? DesignTokens.Typography.template : DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(alignment)
                .lineLimit(axis == .vertical ? 1 ... 6 : 1 ... 1)
                .focused($focusState)
                .onSubmit { onSubmit?() }
                .accessibilityLabel(accessibilityName)
        }
    }

    private var ringSoft: Color {
        switch severity {
        case .error: DesignTokens.Colors.dangerSoft
        case .warning: DesignTokens.Colors.warningSoft
        case nil: DesignTokens.Colors.accentSoft(for: colorScheme)
        }
    }
}
