// ApprovalChannelEditor — the "<name> · <kind>" group of Settings › Approval channels (D-146): Name with the slug
// Flows use, then per kind This Mac's note, Slack's, Discord's or Teams' fields with credential popups by name
// ("New credential…" saves through the Credentials path), Who can answer chips, the vendor URL with Copy (D-129) and
// "Show me how". Saves on commit (↩ or leaving the field). Also the field it uses and the pane's two sheets.

import FlowServices
import FlowStore
import SwiftUI

struct ApprovalChannelEditor: View {
    @Bindable var model: ApprovalChannelsModel
    let row: ApprovalChannelsModel.Row
    var focus: FocusState<ApprovalFocus?>.Binding
    let credentialNames: [String]

    private var kind: ApprovalChannelRecord.Kind {
        row.record.kind
    }

    private var draft: Binding<ApprovalChannelDraft> {
        Binding(
            get: { model.draft ?? ApprovalChannelDraft(row.record) },
            set: { model.draft = $0 }
        )
    }

    var body: some View {
        SettingsGroup(title: "\(row.record.name) · \(kind.word)") {
            LabeledRow("Name") {
                field("Name", text: draft.name, value: .name)
            }
            if let slug = model.draftSlug {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    Text("Flows name it")
                    Text(slug).font(DesignTokens.Typography.template)
                }
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.leading, LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2)
            }
            switch kind {
            case .mac:
                SettingsNote(text: ApprovalChannelsText.macNote)
            case .slack:
                tokenRow("Bot token", help: "Starts with xoxb-.")
                credentialRow(
                    "Signing secret", selection: draft.signingSecret,
                    request: .init(preset: ApprovalChannelDraft.signingCredential, target: .signingSecret)
                )
                SettingsNote(text: "Checks that each click really comes from Slack.")
                LabeledRow("Channel ID") {
                    field(
                        "Channel ID",
                        text: draft.channelID,
                        value: .field(.channelID),
                        placeholder: "C0123ABCD",
                        monospaced: true
                    )
                }
                responders
            case .discord:
                tokenRow("Bot token", help: "Sent to Discord as “Bot <token>”.")
                LabeledRow("Public key", message: draft.wrappedValue.publicKeyMessage.map { .error($0) }) {
                    field(
                        "Public key",
                        text: draft.publicKey,
                        value: .field(.publicKey),
                        placeholder: "64 characters from General Information",
                        monospaced: true
                    )
                }
                SettingsNote(text: "From General Information. It is public, so it is kept here, not in Credentials.")
                LabeledRow("Channel ID") {
                    field("Channel ID", text: draft.channelID, value: .field(.channelID), monospaced: true)
                }
                responders
            case .teams:
                LabeledRow("App ID") {
                    field("App ID", text: draft.appID, value: .field(.appID), monospaced: true)
                }
                tokenRow("App password", help: nil)
                LabeledRow("Tenant ID") {
                    field("Tenant ID", text: draft.tenantID, value: .field(.tenantID), monospaced: true)
                }
                responders
            }
            if let label = ApprovalChannelsText.vendorURLLabel(kind) {
                vendorURL(label)
            }
            if let guide = ApprovalGuides.guide(for: kind) {
                TextButton("Show me how") { model.showGuide(guide, from: row.id) }
                    .padding(.leading, LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2)
            }
        }
    }

    private func field(
        _ label: String, text: Binding<String>, value: ApprovalFocus, placeholder: String = "",
        monospaced: Bool = false
    ) -> some View {
        ApprovalTextField(
            label, text: text, placeholder: placeholder, monospaced: monospaced, focus: focus, value: value,
            onSubmit: { Task { await model.commitDraft() } }
        )
    }

    @ViewBuilder
    private func tokenRow(_ label: String, help: String?) -> some View {
        if let preset = ApprovalChannelDraft.tokenCredential(for: kind) {
            credentialRow(label, selection: draft.token, request: .init(preset: preset, target: .token))
            if let help {
                SettingsNote(text: help)
            }
        }
    }

    /// A credential popup over credential names plus "New credential…"; a pick saves at once.
    private func credentialRow(
        _ label: String, selection: Binding<String>, request: ApprovalChannelsModel.NewCredentialRequest
    ) -> some View {
        LabeledRow(label) {
            CredentialPickerControl(
                label,
                names: credentialNames,
                selection: Binding(
                    get: { selection.wrappedValue },
                    set: { name in
                        selection.wrappedValue = name
                        Task { await model.commitDraft() }
                    }
                ),
                onNew: { model.newCredential = request }
            )
            .frame(maxWidth: DesignTokens.Metrics.guideSecretFieldWidth)
        }
    }

    @ViewBuilder
    private var responders: some View {
        LabeledRow("Who can answer") {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                if !draft.wrappedValue.responders.isEmpty {
                    ChipRow {
                        ForEach(draft.wrappedValue.responders, id: \.self) { id in
                            Chip(id) { Task { await model.removeResponder(id) } }
                        }
                    }
                }
                ApprovalTextField(
                    "Who can answer", text: $model.responderText, placeholder: "Paste a member ID",
                    monospaced: true, focus: focus, value: .field(.whoCanAnswer),
                    onSubmit: { Task { await model.commitDraft() } }
                )
            }
        }
        SettingsNote(text: "Every Approval in this channel uses this list unless it names its own.")
    }

    private func vendorURL(_ label: String) -> some View {
        LabeledRow(label) {
            if let url = model.vendorURL(kind) {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text(url)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    CopyButton("Copy") { CopyJSON.copyToPasteboard(url) }
                        .accessibilityLabel("Copy \(label)")
                }
            } else {
                Text(ApprovalChannelsText.vendorURLMissing)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
    }
}

/// A single-line field in the `FieldTextInput` look whose focus the pane drives ("Fill in <field>", Rename).
struct ApprovalTextField: View {
    let label: String
    @Binding var text: String
    let placeholder: String
    let monospaced: Bool
    var focus: FocusState<ApprovalFocus?>.Binding
    let value: ApprovalFocus
    let severity: FieldMessage.Severity?
    let onSubmit: () -> Void

    init(
        _ label: String, text: Binding<String>, placeholder: String = "", monospaced: Bool = false,
        focus: FocusState<ApprovalFocus?>.Binding, value: ApprovalFocus, severity: FieldMessage.Severity? = nil,
        onSubmit: @escaping () -> Void
    ) {
        self.label = label
        _text = text
        self.placeholder = placeholder
        self.monospaced = monospaced
        self.focus = focus
        self.value = value
        self.severity = severity
        self.onSubmit = onSubmit
    }

    private var focused: Bool {
        focus.wrappedValue == value
    }

    private var ring: Color {
        switch severity {
        case .error: DesignTokens.Colors.danger
        case .warning: DesignTokens.Colors.warning
        case nil: focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border
        }
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? DesignTokens.Typography.template : DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .focused(focus, equals: value)
            .onSubmit(onSubmit)
            .accessibilityLabel(label)
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.popupFieldHeight)
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(ring, lineWidth: DesignTokens.Metrics.hairline)
            )
    }
}

/// The D-105 confirm before deleting a channel.
struct DeleteApprovalChannelSheet: View {
    let name: String
    let onCancel: () -> Void
    let onDelete: () -> Void

    static let message = "Flows that ask in it fail with “unknown channel” until you choose another. Its "
        + "credentials stay in Credentials."

    var body: some View {
        SheetFrame(title: "Delete “\(name)”?") {
            Text(Self.message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            SecondaryButton("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Delete", action: onDelete)
                .buttonStyle(DangerButtonStyle())
        }
        .escapeAction { onCancel() }
    }
}

/// "New credential…" from a channel's credential popup: the preset name (editable), its kind, the secret. Saved
/// through the Credentials section's path; the value is cleared at once and never shown.
struct NewApprovalCredentialSheet: View {
    let request: ApprovalChannelsModel.NewCredentialRequest
    let onCancel: () -> Void
    let onSave: (String, String) async -> ApprovalCredentialSave

    @State private var name: String
    @State private var secret = ""
    @State private var busy = false
    @State private var message: String?

    init(
        request: ApprovalChannelsModel.NewCredentialRequest,
        onCancel: @escaping () -> Void,
        onSave: @escaping (String, String) async -> ApprovalCredentialSave
    ) {
        self.request = request
        self.onCancel = onCancel
        self.onSave = onSave
        _name = State(initialValue: request.preset.name)
    }

    var body: some View {
        SheetFrame(title: "New credential") {
            LabeledRow("Name") {
                TextFieldControl("Name", text: $name, placeholder: request.preset.name, monospaced: true)
            }
            LabeledRow("Kind") {
                Text(CredentialsFormat.kindLabel(request.preset.kind))
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
            }
            LabeledRow("Secret") { SecretFieldInput(text: $secret, label: "Secret") }
            Text("Stored in the macOS Keychain and never shown again after saving.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            if let message {
                Text(message)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            SecondaryButton("Cancel") { cancel() }
                .keyboardShortcut(.cancelAction)
            PrimaryButton("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(busy || secret.isEmpty)
        }
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .onDisappear { secret = "" }
        .escapeAction { cancel() }
        .submitAction { save() }
    }

    private func cancel() {
        secret = ""
        onCancel()
    }

    private func save() {
        guard !busy, !secret.isEmpty else { return }
        busy = true
        let value = secret
        secret = ""
        Task {
            let result = await onSave(name, value)
            busy = false
            if case let .refused(line) = result {
                message = line
            }
        }
    }
}

#Preview("Delete channel") {
    ControlPreviewPair {
        DeleteApprovalChannelSheet(name: "Home alerts", onCancel: {}, onDelete: {})
    }
}
