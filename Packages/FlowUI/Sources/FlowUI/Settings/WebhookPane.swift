// WebhookPane — listener configuration (ADR 0020, DESIGN §10).

import FlowServices
import SwiftUI

struct WebhookPane: View {
    let model: AppModel
    @Bindable var settings: SettingsModel

    var body: some View {
        PaneScaffold(title: "Webhook server") {
            SettingsGroup(title: "Listener") {
                LabeledRow("Always on") {
                    AccentSwitch("", isOn: $settings.webhook.alwaysOn)
                }
                SettingsNote(text: "Keep the listener up even when no Flow has a Webhook trigger.")
                LabeledRow("Bind to") {
                    SegmentedControl(
                        selection: $settings.webhook.bindLAN, options: [false, true],
                        accessibilityLabel: "Bind address"
                    ) { $0 ? "0.0.0.0" : "127.0.0.1" }
                }
                if let warning = settings.webhook.lanWarning {
                    SettingsNote(text: warning, tone: .warning)
                }
                LabeledRow("Port", message: settings.webhook.portMessage.map { .error($0) }) {
                    TextFieldControl("Port", text: $settings.webhook.portText, placeholder: "8642")
                        .frame(width: 100)
                }
                LabeledRow("Base URL") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        Text(settings.webhook.baseURL())
                            .font(DesignTokens.Typography.template)
                            .foregroundStyle(DesignTokens.Colors.textPrimary)
                            .textSelection(.enabled)
                        Button("Copy") {
                            CopyJSON.copyToPasteboard(settings.webhook.baseURL())
                            model.message = "Copied base URL"
                        }
                        .buttonStyle(TextButtonStyle())
                        .disabled(!settings.webhook.isValid)
                    }
                }
                LabeledRow("Status") { listenerState }
                LabeledRow("") {
                    HStack(spacing: DesignTokens.Spacing.sp2) {
                        Button(settings.webhookBusy ? "Applying…" : "Apply") { Task { await settings.applyWebhook() } }
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!settings.webhook.isValid || settings.webhookBusy)
                        if settings.webhookBusy {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                SettingsNote(text: "macOS may ask to allow incoming connections the first time.")
                if let note = settings.webhookNote {
                    SettingsNote(text: note)
                }
            }
        }
        .task { await settings.loadWebhook() }
    }

    @ViewBuilder
    private var listenerState: some View {
        switch model.observer.status.webhook {
        case .stopped:
            Text("Stopped").font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.textSecondary)
        case let .listening(port):
            HStack(spacing: DesignTokens.Spacing.sp2) {
                StatusDot(.ok)
                Text("Listening on port \(String(port))").font(DesignTokens.Typography.body)
            }
        case let .failed(message):
            Text("Failed: \(message)").font(DesignTokens.Typography.body).foregroundStyle(DesignTokens.Colors.danger)
        }
    }
}

#Preview("Webhook server") {
    let model = ShellPreview.model()
    WebhookPane(model: model, settings: SettingsModel(runtime: model.runtime))
        .frame(width: 600, height: 480)
}
