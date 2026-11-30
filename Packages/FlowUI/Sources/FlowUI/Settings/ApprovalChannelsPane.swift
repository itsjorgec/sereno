// ApprovalChannelsPane — Settings › Approval channels (D-146, ADR 0040 §4 to §6, mockup 11): the channel list with
// status and switches, the selected channel's editor, Public URL / Forward to / Port / Listener with "Check
// reachability" (one request, on the click only), and Activity counts. "Show me how" replaces the content with a
// guide (D-147). Everything goes through `ApprovalChannelsModel` and the runtime; no token is ever shown.

import FlowServices
import FlowStore
import SwiftUI

struct ApprovalChannelsPane: View {
    let app: AppModel
    @State private var model: ApprovalChannelsModel
    @FocusState private var focus: ApprovalFocus?

    init(app: AppModel) {
        self.app = app
        _model = State(initialValue: ApprovalChannelsModel(
            service: RuntimeApprovalChannelsService(app: app), defaults: app.defaults
        ))
    }

    var body: some View {
        Group {
            if let guide = model.openGuide {
                GuideView(
                    guide: guide,
                    values: model.guideValues,
                    progress: model.guideProgress,
                    backTitle: ApprovalChannelsText.title,
                    onBack: { model.closeGuide() },
                    onToggle: { model.toggleStep($0) },
                    onFill: { field in Task { await model.fill(field) } },
                    onSaveCredential: { index, name, kind, secret in
                        await model.saveCredential(step: index, name: name, kind: kind, secret: secret)
                    },
                    prerequisite: prerequisite(for: guide)
                )
            } else {
                content
            }
        }
        .task { await follow() }
        .onChange(of: focus) { old, _ in commit(leaving: old) }
        .onChange(of: model.focusRequest) { applyFocusRequest() }
        .onChange(of: model.openGuide) { applyFocusRequest() }
        .sheet(item: $model.pendingDelete) { row in
            DeleteApprovalChannelSheet(
                name: row.record.name,
                onCancel: { model.pendingDelete = nil },
                onDelete: { Task { await model.confirmDelete() } }
            )
            .presentationSizing(.fitted)
        }
        .sheet(item: $model.newCredential) { request in
            NewApprovalCredentialSheet(
                request: request,
                onCancel: { model.newCredential = nil },
                onSave: { name, secret in await model.saveNewCredential(request, name: name, secret: secret) }
            )
            .presentationSizing(.fitted)
        }
        .blocksNavigation(while: model.pendingDelete != nil || model.newCredential != nil)
    }

    /// Loads once, then re-reads the list and the status on every `approvalsChanged` until the pane goes. Never
    /// checks reachability.
    private func follow() async {
        // Subscribed before the first read, so a change made while it loads is not missed.
        let events = app.runtime.events()
        await model.load()
        await app.observer.refresh()
        for await event in events {
            if case .approvalsChanged = event {
                await model.reloadChannels()
                await app.observer.refresh()
            }
        }
    }

    private func commit(leaving old: ApprovalFocus?) {
        guard let old else { return }
        Task {
            if old == .field(.publicURL) {
                await model.commitPublicURL()
            } else {
                await model.commitDraft()
            }
        }
    }

    private func applyFocusRequest() {
        guard let request = model.focusRequest, model.openGuide == nil else { return }
        model.focusRequest = nil
        Task {
            await Task.yield()
            focus = request
        }
    }

    /// A remote channel's guide with no Public URL set opens the Funnel guide first (D-147).
    private func prerequisite(for guide: Guide) -> (title: String, open: () -> Void)? {
        guard ApprovalChannelsModel.kind(of: guide) != nil, model.publicURL == nil else { return nil }
        return ("You need a public URL first: set up Tailscale Funnel", {
            model.showGuide(ApprovalGuides.tailscaleFunnel)
        })
    }

    // MARK: - Content

    private var content: some View {
        PaneScaffold(title: ApprovalChannelsText.title) {
            guideMenu
        } content: {
            Text(ApprovalChannelsText.intro)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, DesignTokens.Spacing.sp2)
            channels
            if let row = model.selectedRow, model.draft != nil {
                ApprovalChannelEditor(model: model, row: row, focus: $focus, credentialNames: model.credentialNames)
            }
            publicURLGroup
            activity
        }
    }

    private var guideMenu: some View {
        Menu {
            ForEach(ApprovalGuides.all) { guide in
                Button(Self.menuTitle(guide)) { model.showGuide(guide) }
            }
        } label: {
            Text("Show me how")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Show me how")
    }

    /// The header menu's names (D-146): Tailscale Funnel, Cloudflare Tunnel, Slack, Discord, Teams.
    nonisolated static func menuTitle(_ guide: Guide) -> String {
        guide.title.hasPrefix("Set up ") ? String(guide.title.dropFirst("Set up ".count))
            .replacingOccurrences(of: " approvals", with: "") : guide.title
    }

    // MARK: Channels

    private var channels: some View {
        SettingsGroup(title: "Channels") {
            VStack(spacing: 0) {
                ForEach(model.rows) { row in
                    ApprovalChannelRowView(
                        row: row,
                        selected: row.id == model.selectedID,
                        onSelect: {
                            Task {
                                await model.commitDraft()
                                model.select(row.id)
                            }
                        },
                        onToggle: { on in Task { await model.setEnabled(on, for: row.id) } },
                        onRename: { model.rename(row.id) },
                        onDelete: { model.requestDelete(row.id) }
                    )
                }
            }
            .background(
                DesignTokens.Colors.surfaceRaised,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: DesignTokens.Metrics.hairline)
            )
            Menu {
                ForEach(ApprovalChannelRecord.Kind.addable, id: \.self) { kind in
                    Button(kind.word) { Task { await model.add(kind) } }
                }
            } label: {
                Text("Add channel")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.top, DesignTokens.Spacing.sp1)
            if let error = model.errorMessage {
                Text(error)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Public URL

    private var publicURLGroup: some View {
        SettingsGroup(title: "Public URL") {
            LabeledRow("Public URL", message: publicURLMessage) {
                ApprovalTextField(
                    "Public URL", text: $model.publicURLText,
                    placeholder: ApprovalChannelsText.publicURLPlaceholder, monospaced: true,
                    focus: $focus, value: .field(.publicURL),
                    severity: publicURLMessage?.severity,
                    onSubmit: { Task { await model.commitPublicURL() } }
                )
            }
            if case let .note(text) = model.publicURLLine {
                SettingsNote(text: text)
            }
            SettingsNote(text: ApprovalChannelsText.publicURLHelp)
            LabeledRow("Forward to") {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    Text(model.forwardAddress)
                        .font(DesignTokens.Typography.template)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .textSelection(.enabled)
                    CopyButton("Copy") { CopyJSON.copyToPasteboard(model.forwardAddress) }
                        .accessibilityLabel("Copy Forward to")
                }
            }
            SettingsNote(text: ApprovalChannelsText.forwardHelp)
            LabeledRow("Port", message: model.portMessage.map { .error($0) }) {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    TextFieldControl("Port", text: $model.portText, placeholder: "8645")
                        .frame(width: 100)
                    SecondaryButton("Apply", density: .dense) { Task { await model.applyPort() } }
                        .disabled(model.portMessage != nil)
                }
            }
            if let note = model.portNote {
                SettingsNote(text: note)
            }
            LabeledRow("Listener") { listener }
            LabeledRow("") { reachabilityButton }
            if let line = model.reachabilityLine {
                SettingsNote(text: line, tone: model.checking ? .plain : model.reachabilityPassed ? .success : .danger)
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                TextButton("Show me how") { model.showGuide(ApprovalGuides.tailscaleFunnel) }
                TextButton("Use Cloudflare Tunnel instead") { model.showGuide(ApprovalGuides.cloudflareTunnel) }
            }
            .padding(.leading, LabeledRow<EmptyView>.labelWidth + DesignTokens.Spacing.sp2)
        }
    }

    private var publicURLMessage: FieldMessage? {
        if case let .error(text) = model.publicURLLine {
            return .error(text)
        }
        return nil
    }

    @ViewBuilder
    private var listener: some View {
        let state = app.observer.status.approvals.listener
        let text = ApprovalChannelsText.listener(state)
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

    private var reachabilityButton: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            SecondaryButton("Check reachability", density: .dense) {
                Task { await model.checkReachability() }
            }
            .disabled(model.reachabilityBlocker != nil || model.checking)
            .help(model.reachabilityBlocker ?? "")
            if let consent = model.consentLine {
                Text(consent)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Activity

    private var activity: some View {
        SettingsGroup(title: "Activity") {
            ForEach(ApprovalChannelsText.activity(app.observer.status.approvals.activity), id: \.self) { line in
                Text(line)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
    }
}

// MARK: - Row

/// One 28 pt channel row (D-146): glyph, name, kind word, "2 waiting", status, switch, ⋯ menu.
private struct ApprovalChannelRowView: View {
    let row: ApprovalChannelsModel.Row
    let selected: Bool
    let onSelect: () -> Void
    let onToggle: (Bool) -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    @State private var hovering = false

    private var refusal: String? {
        row.openCount > 0 ? ApprovalChannelStatus.openQuestionsTooltip(row.openCount) : nil
    }

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.sp2) {
            Image(systemName: row.record.kind.glyph)
                .frame(width: DesignTokens.Spacing.sp5)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(row.record.name)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
            Text(row.record.kind.word)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
            if let waiting = ApprovalChannelStatus.waiting(row.openCount) {
                Text(waiting)
                    .font(DesignTokens.Typography.subtitle)
                    .foregroundStyle(DesignTokens.Colors.accent)
            }
            Spacer(minLength: DesignTokens.Spacing.sp2)
            status
            AccentSwitch(
                row.record.enabled ? "Turn off \(row.record.name)" : "Turn on \(row.record.name)",
                isOn: Binding(get: { row.record.enabled }, set: { onToggle($0) })
            )
            .disabled(row.record.enabled && refusal != nil)
            .help(row.record.enabled ? refusal ?? "" : "")
            Menu {
                Button("Rename", action: onRename)
                if !row.record.isBuiltIn {
                    Button("Delete…", role: .destructive, action: onDelete)
                        .disabled(refusal != nil)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(refusal ?? "")
            .accessibilityLabel("More for \(row.record.name)")
        }
        .padding(.horizontal, DesignTokens.Spacing.sp2)
        .frame(minHeight: DesignTokens.Metrics.rowHeight)
        .background(selected ? AnyView(AccentSoftFill()) : AnyView(hovering
                ? DesignTokens.Colors.surfaceHover : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.record.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var status: some View {
        let status = row.status
        HStack(spacing: DesignTokens.Spacing.sp1) {
            switch status.tone {
            case .ready:
                StatusDot(.ok)
                Text(status.text).foregroundStyle(DesignTokens.Colors.textPrimary)
            case .off:
                Text(status.text).foregroundStyle(DesignTokens.Colors.textTertiary)
            case .warning:
                Text(status.text).foregroundStyle(DesignTokens.Colors.warning)
            }
        }
        .font(DesignTokens.Typography.subtitle)
        .lineLimit(1)
        if status.opensNotificationSettings {
            OpenSystemSettingsButton(title: "Open Notifications settings", link: SettingsLinks.notifications)
        }
    }
}

#Preview("Approval channels") {
    let model = ShellPreview.model()
    ApprovalChannelsPane(app: model)
        .frame(width: 640, height: 900)
}
