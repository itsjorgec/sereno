// ShellKeyCommands — the window's key commands (DESIGN §7). Task 6.13 moved every command the menu bar carries
// into `MenuModel` / `ShellMenuBindings`; this view registers those bindings on `MenuActionRelay` and keeps the few
// hidden, shortcut-bearing buttons the menu cannot own:
//
// - ⎋ and ↩ (no menu item can hold a bare key; the canvas binds them too when it is first responder). They are
//   removed, not just disabled, while a ⌘K palette is up in either home (`isPalettePresented`): a disabled SwiftUI
//   shortcut still registers a ⎋ `UIKeyCommand` on the window's hosting controller, which on Catalyst can match
//   the palette field's unhandled ⎋ ahead of the field's `onKeyPress` and swallow it. The palette owns ⎋ then
//   (`PaletteOverlay`),
// - `?` (the help sheet; a bare key, so it stands down while a field is editing).
//
// ⌘K, ⌘F and ⌘⇧F are menu items; ⌘F stays disabled while the sidebar has focus so the sidebar's own ⌘F search
// (`SidebarView`) receives it (D-05).
//
// Ownership of ⌫ / ⇧⌫ / ⌘A / ⌘C / ⌘X / ⌘V / ⌘Z: the canvas owns them as first responder (its priority key commands
// and the standard `delete:` / `copy:` / `cut:` / `paste:` / `selectAll:` responder actions) and the system Edit
// menu forwards Undo/Redo through the window's `UndoManager`. They are no longer duplicated here, so a key press
// reaches exactly one handler and a text field keeps its own.

import FlowEngine
import SwiftUI

struct ShellKeyCommands: View {
    let model: AppModel

    var body: some View {
        @Bindable var launcher = model.palette
        return ZStack {
            key(
                "Keyboard Shortcuts", "?", [],
                enabled: Self.isHelpKeyEnabled(isEditingText: model.isEditingText, textEntry: TextEntryFocus.shared)
            ) { model.palette.isHelpPresented = true }
            if let document = model.document, model.selectedSection == .flows,
               !Self.isPalettePresented(document: document.paletteRequest, model: model.palette.request)
            {
                documentKeys(document)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
        .onAppear { MenuActionRelay.shared.install(ShellMenuBindings.make(model: model)) }
        .onDisappear { MenuActionRelay.shared.removeAll() }
        .sheet(isPresented: $launcher.isHelpPresented) {
            HelpOverlay { model.palette.isHelpPresented = false }
                .presentationSizing(.fitted)
        }
    }

    @ViewBuilder
    private func documentKeys(_ document: EditorDocument) -> some View {
        let editing = !model.isEditingText
        let selection = document.selection
        key("Deselect", .escape, [], enabled: editing && !selection.isEmpty) { document.setSelection([]) }
        key("Focus Inspector", .return, [], enabled: editing && !selection.isEmpty) { document.focusInspector() }
    }

    /// Whether a ⌘K palette is up, on the open document or on the model; the bare ⎋ / ↩ buttons are then absent.
    static func isPalettePresented(document: PaletteRequest?, model: PaletteRequest?) -> Bool {
        document != nil || model != nil
    }

    /// The bare "?" opens the keyboard map only while no text is being typed: neither a field that reports to
    /// `AppModel.isEditingText` (sidebar search, Flow name, inspector) nor one that holds `TextEntryFocus` (the
    /// section tables' and the Data table's search fields, an open header menu) has focus. Whether Catalyst hands a
    /// focused field the "?" before a modifier-less `keyboardShortcut` is not something the code can show, so the
    /// key stands down rather than risk opening the map mid-word.
    static func isHelpKeyEnabled(isEditingText: Bool, textEntry: TextEntryFocus) -> Bool {
        !isEditingText && !textEntry.isActive
    }

    private func key(
        _ title: String,
        _ key: KeyEquivalent,
        _ modifiers: EventModifiers = .command,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(title, action: action)
            .keyboardShortcut(key, modifiers: modifiers)
            .disabled(!enabled)
    }
}

/// Text entry outside the fields that report to `AppModel.isEditingText`: views whose models have no `AppModel`
/// (the section tables' search fields, the Data table's search, a header menu while open) hold it while they take
/// typing, so the shell's bare "?" stands down (`ShellKeyCommands.isHelpKeyEnabled`). One per process: a field in
/// any window counts, which only ever stands a bare key down.
@MainActor
@Observable
final class TextEntryFocus {
    static let shared = TextEntryFocus()

    private var holders: Set<UUID> = []

    /// Whether any holder is typing.
    var isActive: Bool {
        !holders.isEmpty
    }

    /// Records whether `holder` takes typing now; a holder that goes away passes `false`.
    func set(_ holder: UUID, holding: Bool) {
        if holding {
            holders.insert(holder)
        } else {
            holders.remove(holder)
        }
    }
}

extension View {
    /// Holds `TextEntryFocus.shared` while `active` is true and this view is on screen.
    func holdsTextEntry(_ active: Bool) -> some View {
        modifier(TextEntryHold(active: active))
    }
}

private struct TextEntryHold: ViewModifier {
    let active: Bool
    @State private var holder = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { TextEntryFocus.shared.set(holder, holding: active) }
            .onChange(of: active) { _, now in TextEntryFocus.shared.set(holder, holding: now) }
            .onDisappear { TextEntryFocus.shared.set(holder, holding: false) }
    }
}

#Preview("Key commands (invisible)") {
    ShellKeyCommands(model: ShellPreview.model())
}
