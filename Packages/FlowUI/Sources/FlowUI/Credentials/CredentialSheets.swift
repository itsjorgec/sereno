// The Credentials view's sheets (DESIGN §10): New/Edit, Replace secret, Delete. The secret text exists only in
// the sheet's `@State`; it is cleared when the sheet saves, cancels or disappears (ADR 0019). Each sheet with a
// field routes one ⎋ to Cancel and ↩ to its primary action from any single-line field (`.escapeAction`,
// `.submitAction`), the secret field included.

import FlowEngine
import FlowStore
import SwiftUI

/// Title, body and a right-aligned button row at the shared sheet width.
struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(title)
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            content()
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                buttons()
            }
            .padding(.top, DesignTokens.Spacing.sp1)
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surface)
    }
}

/// A password field that matches `FieldTextInput`; write-only by construction (nothing reads it back for display).
/// Inside a container that sets `.escapeAction` it is a masked `EscapeAwareTextField`, so one ⎋ cancels the sheet.
struct SecretFieldInput: View {
    @Binding var text: String
    let label: String
    @FocusState private var focusState: Bool
    @State private var editing = false
    @Environment(\.escapeAction) private var escapeAction
    @Environment(\.submitAction) private var submitAction

    private var focused: Bool {
        focusState || editing
    }

    @ViewBuilder private var input: some View {
        if let escapeAction {
            EscapeAwareTextField(
                placeholder: "",
                text: $text,
                fontSize: DesignTokens.Typography.fsMD - 1,
                monospaced: true,
                isSecure: true,
                accessibilityName: label,
                focused: $editing,
                onEscape: { escapeAction() },
                onSubmit: { submitAction?() }
            )
        } else {
            SecureField("", text: $text)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.template)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .focused($focusState)
                .accessibilityLabel(label)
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
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(focused ? DesignTokens.Colors.accent : DesignTokens.Colors.border, lineWidth: 1)
            )
    }
}

/// The `{{ credentials.name }}` preview under the name field.
struct PlaceholderPreview: View {
    let name: String

    var body: some View {
        Text("{{ credentials.\(name.isEmpty ? "name" : name) }}")
            .font(DesignTokens.Typography.mono(12))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
    }
}

// MARK: - New / Edit

struct CredentialFormSheet: View {
    enum Mode: Hashable {
        case create
        case edit(String)
    }

    let model: CredentialsModel
    let mode: Mode
    let onReplaceSecret: (String) -> Void
    let onFinish: (String?) -> Void

    @State private var name = ""
    @State private var kind: CredentialKind? = .apiKey
    @State private var note = ""
    @State private var secret = ""
    @State private var busy = false
    @State private var seeded = false

    private var editingName: String? {
        if case let .edit(name) = mode {
            name
        } else {
            nil
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    private var nameMessage: FieldMessage? {
        guard editingName == nil, !trimmedName.isEmpty else { return nil }
        switch model.nameIssue(for: trimmedName) {
        case .invalid: return .error("Use lowercase letters, digits and underscores, starting with a letter.")
        case .taken: return .error("A credential named “\(trimmedName)” already exists.")
        case nil: return nil
        }
    }

    private var canSave: Bool {
        guard !busy else { return false }
        if editingName != nil {
            return true
        }
        return model.nameIssue(for: trimmedName) == nil && !secret.isEmpty
    }

    var body: some View {
        SheetFrame(title: editingName == nil ? "Add credential" : "Edit credential") {
            LabeledRow("Name", message: nameMessage) {
                if let editingName {
                    Text(editingName)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                } else {
                    TextFieldControl("Name", text: $name, placeholder: "my_api_key", monospaced: true)
                }
            }
            LabeledRow("") { PlaceholderPreview(name: editingName ?? trimmedName) }
            LabeledRow("Kind") {
                PopupButton(
                    selection: $kind,
                    items: CredentialKind.allCases.map { PopupItem($0, title: CredentialsFormat.kindLabel($0)) },
                    accessibilityLabel: "Kind"
                )
            }
            if let editingName {
                LabeledRow("Secret") {
                    HStack {
                        Text("••••••••••••")
                            .font(DesignTokens.Typography.template)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                        Spacer(minLength: 0)
                        TextButton("Replace secret…") { onReplaceSecret(editingName) }
                    }
                }
            } else {
                LabeledRow("Secret") { SecretFieldInput(text: $secret, label: "Secret") }
            }
            Text("Stored in the macOS Keychain and never shown again after saving.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            LabeledRow("Note") { TextFieldControl("Note", text: $note, placeholder: "Optional") }
        } buttons: {
            SecondaryButton("Cancel") { finish(nil) }
                .keyboardShortcut(.cancelAction)
            PrimaryButton("Save") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .onAppear(perform: seedIfEditing)
        .onDisappear { secret = "" }
        .escapeAction { finish(nil) }
        .submitAction { save() }
    }

    private func seedIfEditing() {
        guard !seeded, let editingName, let item = model.item(named: editingName) else { return }
        seeded = true
        kind = item.kind
        note = item.note ?? ""
    }

    private func save() {
        // ↩ in a field and the `.defaultAction` shortcut may both report one press; the second sees `busy`.
        guard canSave else { return }
        busy = true
        let chosenKind = kind ?? .custom
        let value = secret
        secret = ""
        Task {
            let saved: Bool
            let resultName: String
            if let editingName {
                resultName = editingName
                saved = await model.update(name: editingName, kind: chosenKind, note: note)
            } else {
                resultName = trimmedName
                saved = await model.create(name: resultName, kind: chosenKind, secret: value, note: note)
            }
            busy = false
            if saved {
                finish(resultName)
            }
        }
    }

    private func finish(_ saved: String?) {
        secret = ""
        onFinish(saved)
    }
}

// MARK: - Replace secret

struct ReplaceSecretSheet: View {
    let model: CredentialsModel
    let name: String
    let onFinish: (String?) -> Void

    @State private var secret = ""
    @State private var busy = false

    var body: some View {
        SheetFrame(title: "Replace secret") {
            Text("The new value replaces the one in the Keychain for \(name). The current secret is never shown.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LabeledRow("New secret") { SecretFieldInput(text: $secret, label: "New secret") }
        } buttons: {
            SecondaryButton("Cancel") { finish(nil) }
                .keyboardShortcut(.cancelAction)
            PrimaryButton("Replace") { save() }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
        }
        .onDisappear { secret = "" }
        .escapeAction { finish(nil) }
        .submitAction { save() }
    }

    private var canSave: Bool {
        !secret.isEmpty && !busy
    }

    private func save() {
        // ↩ in the field and the `.defaultAction` shortcut may both report one press; the second sees `busy`.
        guard canSave else { return }
        busy = true
        let value = secret
        secret = ""
        Task {
            let saved = await model.replaceSecret(name: name, with: value)
            busy = false
            if saved {
                finish(name)
            }
        }
    }

    private func finish(_ saved: String?) {
        secret = ""
        onFinish(saved)
    }
}

// MARK: - Delete

struct DeleteCredentialSheet: View {
    let model: CredentialsModel
    let name: String
    let onOpenUse: (CredentialUse) -> Void
    let onFinish: (String?) -> Void

    @State private var blockedBy: [CredentialUse] = []
    @State private var busy = false

    private var uses: [CredentialUse] {
        blockedBy.isEmpty ? model.uses(of: name) : blockedBy
    }

    var body: some View {
        SheetFrame(title: uses.isEmpty ? "Delete “\(name)”?" : "“\(name)” is in use") {
            if uses.isEmpty {
                Text("The secret is removed from the Keychain. This cannot be undone.")
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(
                    "These actions resolve \(Text("{{ credentials.\(name) }}").font(DesignTokens.Typography.mono(12))) "
                        + "at run time. Remove those references, then delete the credential."
                )
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                CredentialUseList(uses: uses) { use in
                    onOpenUse(use)
                    onFinish(nil)
                }
            }
        } buttons: {
            if uses.isEmpty {
                SecondaryButton("Cancel") { onFinish(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Delete") { delete() }
                    .buttonStyle(DangerButtonStyle())
                    .disabled(busy)
            } else {
                PrimaryButton("Done") { onFinish(nil) }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func delete() {
        busy = true
        Task {
            let outcome = await model.delete(name: name)
            busy = false
            switch outcome {
            case .deleted: onFinish(name)
            case let .blocked(uses): blockedBy = uses
            case .failed: onFinish(nil)
            }
        }
    }
}

/// `danger` fill, `textOnAccent` label.
struct DangerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DesignTokens.Typography.ui(
                DesignTokens.Typography.fsMD,
                weight: DesignTokens.Typography.weightMedium
            ))
            .foregroundStyle(DesignTokens.Colors.textOnAccent)
            .padding(.horizontal, DesignTokens.Spacing.sp3)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .background(
                DesignTokens.Colors.danger,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
    }
}

/// "<flow> › <action>" rows; each opens the Flow.
struct CredentialUseList: View {
    let uses: [CredentialUse]
    let onOpen: (CredentialUse) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(uses, id: \.self) { use in
                Button { onOpen(use) } label: {
                    Text("\(use.flowSlug) › \(use.actionSlug)")
                        .font(DesignTokens.Typography.mono(11))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .padding(.horizontal, DesignTokens.Spacing.sp2)
                        .padding(.vertical, DesignTokens.Spacing.sp1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(use.flowSlug), action \(use.actionSlug)")
            }
        }
    }
}
