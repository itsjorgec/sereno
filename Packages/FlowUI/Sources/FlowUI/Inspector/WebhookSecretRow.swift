// WebhookSecretRow — under the Webhook trigger's Secret field, while Secret is empty (Sereno generated it): a masked
// `•••••••` (never the value, never a reveal), Copy and Rotate (ADR 0047, D-181 as amended 2026-12-17). Both ask for
// Touch ID on every press; Rotate is confirmed first. State and words live in `WebhookSecretModel`.

import FlowEngine
import SwiftUI

struct WebhookSecretRow: View {
    let document: EditorDocument
    let model: AppModel?
    let action: Action

    @State private var secrets: WebhookSecretModel?

    var body: some View {
        let working = secrets?.isWorking ?? true
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Text(WebhookSecretText.masked)
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .padding(.horizontal, DesignTokens.Spacing.sp2)
                    .padding(.vertical, DesignTokens.Spacing.sp1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignTokens.Colors.surfaceSunken)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                    .accessibilityLabel("Generated secret, hidden")
                SecondaryButton(WebhookSecretText.copy, systemImage: "doc.on.doc", density: .dense) { copy() }
                    .disabled(working)
                    .accessibilityHint("Asks for Touch ID, then copies the secret for 2 minutes")
                SecondaryButton(WebhookSecretText.rotate, systemImage: "arrow.triangle.2.circlepath", density: .dense) {
                    secrets?.requestRotate(action)
                }
                .disabled(working)
                .accessibilityHint("Asks to confirm, then Touch ID, then replaces the secret")
            }
            Text(WebhookSecretText.help)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, InspectorMetrics.controlInset)
        .onAppear {
            if secrets == nil, let model {
                secrets = WebhookSecretModel.live(app: model)
            }
        }
        .alert(
            WebhookSecretText.rotateTitle(path: WebhookSecretModel.path(action)),
            isPresented: Binding(
                get: { secrets?.rotatePendingFor == action.id },
                set: {
                    if !$0 {
                        secrets?.rotatePendingFor = nil
                    }
                }
            )
        ) {
            Button(WebhookSecretText.cancel, role: .cancel) {}
            Button(WebhookSecretText.rotateConfirm, role: .destructive) { rotate() }
        } message: {
            Text(WebhookSecretText.rotateMessage)
        }
        .blocksNavigation(while: secrets?.rotatePendingFor == action.id)
    }

    /// The trigger as the document holds it now (the row may have been drawn from an older value).
    private var current: Action? {
        document.flow.actions.first { $0.id == action.id }
    }

    private func copy() {
        guard let secrets, let current else { return }
        let flow = document.flow
        Task { await secrets.copy(flow: flow, action: current) }
    }

    private func rotate() {
        guard let secrets, let current else { return }
        let flow = document.flow
        let listen = document.webhookListen
        Task { await secrets.rotate(flow: flow, action: current, listen: listen) }
    }
}

#Preview("WebhookSecretRow") {
    let action = Action(slug: "alarm", type: .webhook, name: "Alarm", config: ["path": "unifi-alarm"])
    let document = EditorDocument(flow: Flow(slug: "alarms", name: "Alarms", actions: [action]), runtime: nil)
    return ControlPreviewPair {
        WebhookSecretRow(document: document, model: nil, action: action)
    }
}
