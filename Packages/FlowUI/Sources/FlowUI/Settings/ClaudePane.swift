// ClaudePane — Settings › Claude: access for Claude Code through the loopback MCP server (D-139, ADR 0039 §6).
// The token shows masked until Reveal; Reveal, Copy connect line, Rotate and turning access on ask for Touch ID
// (ADR 0038 note 2026-11-17). The token never goes into a tooltip, a log line or an export.

import FlowServices
import SwiftUI

struct ClaudePane: View {
    let model: AppModel
    @Bindable var settings: SettingsModel

    static let firstRunText = "Once you allow it, Claude on this Mac can read your devices, Flows, runs and data and "
        + "add Flows that start disabled; what the client does with what it reads is your choice."
    static let tokenNote = "Claude Code stores this token in its own config file. Rotate it to revoke access."
    static let maskedToken = "••••••••"

    var body: some View {
        PaneScaffold(title: "Claude") {
            if !settings.mcpBase.enabled {
                Text(Self.firstRunText)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, DesignTokens.Spacing.sp2)
            }
            access
            token
            activity
        }
        .task { await follow() }
        .onDisappear { settings.mcpPaneDisappeared() }
        .sheet(isPresented: $settings.mcpRotatePending) {
            RotateTokenSheet(
                onCancel: { settings.cancelMCPRotate() },
                onRotate: { Task { await settings.rotateMCPToken() } }
            )
            .presentationSizing(.fitted)
        }
    }

    /// Loads the stored values, then refreshes the status on every `mcpChanged` until the pane goes.
    private func follow() async {
        await settings.loadMCP()
        await model.observer.refresh()
        for await event in model.runtime.events() {
            if case .mcpChanged = event {
                await model.observer.refresh()
            }
        }
    }

    private var enabled: Binding<Bool> {
        Binding(
            get: { settings.mcp.enabled },
            set: { on in
                settings.mcp.enabled = on
                Task { await settings.applyMCP() }
            }
        )
    }

    private var access: some View {
        SettingsGroup(title: "Access") {
            LabeledRow("Access") {
                AccentSwitch("Allow Claude on this Mac", isOn: enabled, showsLabel: true)
                    .disabled(settings.mcpBusy)
            }
            LabeledRow("Port", message: settings.mcp.portMessage.map { .error($0) }) {
                TextFieldControl("Port", text: $settings.mcp.portText, placeholder: "8643")
                    .frame(width: 100)
            }
            LabeledRow("Status") { status }
            LabeledRow("") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Button(settings.mcpBusy ? "Applying…" : "Apply") { Task { await settings.applyMCP() } }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!settings.mcp.isValid || settings.mcpBusy)
                    if settings.mcpBusy {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            if let note = settings.mcpNote {
                SettingsNote(text: note)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        let state = model.observer.status.mcp.state
        let text = MCPForm.statusText(state)
        switch state {
        case .off:
            Text(text).font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.textSecondary)
        case .listening:
            HStack(spacing: DesignTokens.Spacing.sp2) {
                StatusDot(.ok)
                Text(text).font(DesignTokens.Typography.body)
            }
        case .failed:
            Text(text).font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.danger)
        }
    }

    private var token: some View {
        SettingsGroup(title: "Token") {
            LabeledRow("Token") {
                Text(settings.mcpRevealedToken ?? Self.maskedToken)
                    .font(DesignTokens.Typography.template)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityLabel(settings.mcpRevealedToken == nil ? "Token, hidden" : "Token")
            }
            LabeledRow("") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    if settings.mcpRevealedToken == nil {
                        SecondaryButton("Reveal") { Task { await settings.revealMCPToken() } }
                            .disabled(settings.mcpBusy)
                    } else {
                        SecondaryButton("Hide") { settings.hideMCPToken() }
                    }
                    ConnectLineButton(confirmation: settings.mcpCopyConfirmation) {
                        Task { await settings.copyMCPConnectLine() }
                    }
                    .disabled(settings.mcpBusy)
                    SecondaryButton("Rotate…") { settings.requestMCPRotate() }
                        .disabled(settings.mcpBusy)
                }
            }
            SettingsNote(text: Self.tokenNote)
        }
    }

    private var activity: some View {
        SettingsGroup(title: "Activity") {
            LabeledRow("Calls") {
                Text(MCPForm.activityText(model.observer.status.mcp))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
        }
    }
}

/// "Copy connect line" in the copy look (D-129), whose "Copied" shows only once Touch ID allowed the copy: the
/// model calls `confirmation.confirm()` after writing the pasteboard, so a refusal shows nothing.
private struct ConnectLineButton: View {
    let confirmation: CopyConfirmation
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text("Copy connect line").lineLimit(1).opacity(confirmation.isCopied ? 0 : 1)
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Image(systemName: "checkmark").foregroundStyle(DesignTokens.Colors.success)
                    Text("Copied").lineLimit(1)
                }
                .opacity(confirmation.isCopied ? 1 : 0)
            }
        }
        .buttonStyle(SecondaryButtonStyle())
        .accessibilityLabel("Copy connect line")
        .accessibilityValue(confirmation.isCopied ? "Copied" : "")
    }
}

/// The D-105 confirm before Rotate: Cancel and a red "Rotate".
private struct RotateTokenSheet: View {
    let onCancel: () -> Void
    let onRotate: () -> Void

    var body: some View {
        SheetFrame(title: "Rotate the access token?") {
            Text("Claude Code stops connecting until you copy the new connect line into it. This cannot be undone.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            SecondaryButton("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Rotate", action: onRotate)
                .buttonStyle(DangerButtonStyle())
        }
    }
}

#Preview("Claude") {
    let model = ShellPreview.model()
    ClaudePane(model: model, settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 560)
}
