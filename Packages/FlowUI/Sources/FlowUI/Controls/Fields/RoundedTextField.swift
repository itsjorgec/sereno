// RoundedTextField — the system rounded-bezel single-line field of the Data and Dashboards sheets and popovers
// (Add table, Import, Rename, Add dashboard, Filter, Promote to column). Inside a container that sets
// `.escapeAction` it is a bordered `EscapeAwareTextField`, so one ⎋ runs that action while the field is focused,
// and ↩ runs the field's own `onSubmit`, else the container's `.submitAction`. Elsewhere it is a SwiftUI
// `TextField` with `.roundedBorder`, as these views drew it before.

import SwiftUI

struct RoundedTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced = false
    /// ↩ in the field; nil leaves ↩ to the container.
    var onSubmit: (@MainActor () -> Void)?
    @Environment(\.escapeAction) private var escapeAction
    @Environment(\.submitAction) private var submitAction

    init(
        _ placeholder: String,
        text: Binding<String>,
        monospaced: Bool = false,
        onSubmit: (@MainActor () -> Void)? = nil
    ) {
        self.placeholder = placeholder
        _text = text
        self.monospaced = monospaced
        self.onSubmit = onSubmit
    }

    var body: some View {
        if let escapeAction {
            EscapeAwareTextField(
                placeholder: placeholder,
                text: $text,
                monospaced: monospaced,
                bordered: true,
                onEscape: { escapeAction() },
                onSubmit: { FieldSubmit.resolve(own: onSubmit, container: submitAction)?() }
            )
        } else if let onSubmit {
            plain.onSubmit { onSubmit() }
        } else {
            plain
        }
    }

    /// The SwiftUI field; no `onSubmit` unless one is given, so ↩ reaches the container's default action as before.
    @ViewBuilder private var plain: some View {
        if monospaced {
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD))
        } else {
            TextField(placeholder, text: $text)
                .textFieldStyle(.roundedBorder)
        }
    }
}

#Preview("Rounded text field") {
    @Previewable @State var text = ""
    ControlPreviewPair {
        RoundedTextField("readings", text: $text, monospaced: true)
        RoundedTextField("Living room", text: $text).escapeAction {}
    }
}
