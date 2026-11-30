// DangerConfirmSheet — the D-105 confirm with a red button, for the waiting-run confirms of D-145: "Turn off
// “<Flow>”?" before a Flow with waiting runs is disabled, and "Cancel this run?" in the runs drawer.

import SwiftUI

struct DangerConfirmSheet: View {
    let title: String
    let message: String
    var cancelTitle = "Cancel"
    let confirmTitle: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        SheetFrame(title: title) {
            Text(message)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            SecondaryButton(cancelTitle, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button(confirmTitle, action: onConfirm)
                .buttonStyle(DangerButtonStyle())
        }
        .escapeAction { onCancel() }
        .presentationSizing(.fitted)
    }
}

/// The shell's D-145 "Turn off “<Flow>”?" sheet over ``AppModel/pendingDisable``.
struct DisableWaitingFlowSheet: ViewModifier {
    let model: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { model.pendingDisable }, set: {
                if $0 == nil {
                    model.cancelDisable()
                }
            })) { pending in
                DangerConfirmSheet(
                    title: pending.title, message: pending.message, confirmTitle: WaitingRunsText.turnOff,
                    onCancel: { model.cancelDisable() },
                    onConfirm: { Task { await model.confirmDisable() } }
                )
            }
            .blocksNavigation(while: model.pendingDisable != nil)
    }
}

#Preview("Danger confirm") {
    ControlPreviewPair {
        DangerConfirmSheet(
            title: "Turn off \u{201C}Porch light guard\u{201D}?",
            message: WaitingRunsText.disableMessage(2), confirmTitle: WaitingRunsText.turnOff,
            onCancel: {}, onConfirm: {}
        )
    }
}
