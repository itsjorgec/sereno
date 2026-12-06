// SettingsView — the Settings main-area section: a 190 pt tab list and one pane (DESIGN §10, mockup 04).

import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @State private var settings: SettingsModel
    @State private var pane: SettingsPane

    init(model: AppModel) {
        self.model = model
        _settings = State(initialValue: SettingsModel(
            runtime: model.runtime,
            confirmSensitive: model.sensitiveConfirmer
        ))
        _pane = State(initialValue: SettingsPane.resolve(link: model.settingsPane, current: .general))
    }

    var body: some View {
        HStack(spacing: 0) {
            nav
            ShellHairline(axis: .vertical)
            paneBody
        }
        .background(DesignTokens.Colors.surface)
        .onAppear(perform: consumeDeepLink)
        .onChange(of: model.settingsPane) { consumeDeepLink() }
        // The pane is part of the Settings place Back / Forward return to (D-101).
        .onChange(of: pane, initial: true) { model.settingsShownPane = pane }
        .onDisappear { model.settingsShownPane = nil }
    }

    private func consumeDeepLink() {
        guard let link = model.settingsPane else { return }
        pane = SettingsPane.resolve(link: link, current: pane)
        model.settingsPane = nil
    }

    private var nav: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            ForEach(SettingsPane.allCases) { item in
                SettingsNavRow(pane: item, selected: item == pane) { pane = item }
            }
            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.sp2)
        .frame(width: DesignTokens.Metrics.settingsNavWidth)
        .frame(maxHeight: .infinity)
        .background(DesignTokens.Colors.surfaceSunken)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }

    @ViewBuilder
    private var paneBody: some View {
        switch pane {
        case .general: GeneralPane(model: model, settings: settings)
        case .homekit: HomeKitPane(model: model)
        case .customCapabilities: CustomCapabilitiesPane(app: model)
        case .notifications: NotificationsPane(settings: settings)
        case .webhook: WebhookPane(model: model, settings: settings)
        case .approvals: ApprovalChannelsPane(app: model)
        case .commands: CommandsPane(app: model)
        case .mcp: MCPPane(model: model, settings: settings)
        case .advanced: AdvancedPane(model: model, settings: settings)
        }
    }
}

private struct SettingsNavRow: View {
    let pane: SettingsPane
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: pane.symbol)
                    .frame(width: DesignTokens.Spacing.sp5)
                    .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary)
                Text(pane.title)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textPrimary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: DesignTokens.Metrics.rowHeight)
            .background(selected ? AnyView(AccentSoftFill()) : AnyView(hovering
                    ? DesignTokens.Colors.surfaceHover : Color.clear))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview("Settings") {
    SettingsView(model: ShellPreview.model())
        .frame(width: 900, height: 600)
}
