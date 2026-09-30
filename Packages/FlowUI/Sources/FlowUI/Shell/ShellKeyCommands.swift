// ShellKeyCommands — the window's key commands (DESIGN §7) as hidden, shortcut-bearing buttons. Commands that
// would steal from a text field (⌫, ⌘A, ⌘C/⌘X/⌘V, ⌘Z/⇧⌘Z) stand down while a shell field is editing
// (`AppModel.isEditingText`); when the canvas (6.2) lands it owns them as first responder and these retire.
// The Edit menu's Undo/Redo reach the same stack through the UndoManager bridge. Menu-bar items are task 6.13.

import FlowEngine
import SwiftUI

struct ShellKeyCommands: View {
    let model: AppModel

    var body: some View {
        ZStack {
            key("Toggle Sidebar", "1") { model.toggleSidebar() }
            key("Toggle Inspector", "2") { model.toggleInspector() }
            key("Toggle Runs Drawer", "j") { model.toggleDrawer() }
            key("New Flow", "n") { Task { await model.createFlow() } }
            key("Settings", ",") { model.showSettings() }
            if let document = model.document, model.selectedSection == .flows {
                documentKeys(document)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func documentKeys(_ document: EditorDocument) -> some View {
        let editing = !model.isEditingText && document.paletteRequest == nil
        let selection = document.selection
        key("Save", "s") { Task { await document.save() } }
        key("Run Flow", "r") { document.runFlow(from: nil) }
        key("Test Action", "r", [.command, .shift], enabled: selection.count == 1) {
            if let slug = selection.first {
                document.testAction(slug)
            }
        }
        key("Export Flow", "e", [.command, .shift]) { Task { await model.requestExport(document.flow.id) } }
        key("Enable or Disable", "e") { toggleEnabled(document) }
        key("Duplicate", "d", enabled: !selection.isEmpty) { document.duplicateActions(selection) }
        key("Add Action", "k") { document.presentPalette() }
        key("Fit to Screen", "0") { document.requestZoom(.fit) }
        key("Actual Size", "0", [.command, .shift]) { document.requestZoom(.actualSize) }
        key("Zoom In", "=") { document.requestZoom(.zoomIn) }
        key("Zoom Out", "-") { document.requestZoom(.zoomOut) }
        key("Select All", "a", enabled: editing) { document.selectAll() }
        key("Delete", .delete, [], enabled: editing && !selection.isEmpty) {
            document.deleteActions(selection, reconnecting: true)
        }
        key("Delete Keeping Gap", .delete, .shift, enabled: editing && !selection.isEmpty) {
            document.deleteActions(selection, reconnecting: false)
        }
        key("Copy", "c", enabled: editing && !selection.isEmpty) { document.copySelection(cut: false) }
        key("Cut", "x", enabled: editing && !selection.isEmpty) { document.copySelection(cut: true) }
        key("Paste", "v", enabled: editing) {
            document.paste(at: document.cursorCanvasPoint ?? document.visibleCanvasCenter)
        }
        key("Undo", "z", enabled: editing && document.canUndo) { document.undo() }
        key("Redo", "z", [.command, .shift], enabled: editing && document.canRedo) { document.redo() }
        key("Deselect", .escape, [], enabled: editing && !selection.isEmpty) { document.setSelection([]) }
        key("Focus Inspector", .return, [], enabled: editing && !selection.isEmpty) { document.focusInspector() }
    }

    /// ⌘E: the selected actions, or the Flow itself when nothing is selected (DESIGN §7).
    private func toggleEnabled(_ document: EditorDocument) {
        let selected = document.flow.actions.filter { document.selection.contains($0.slug) }
        if selected.isEmpty {
            let enabled = !document.flow.enabled
            Task { await model.setEnabled(enabled, for: document.flow.id) }
        } else {
            document.setEnabled(!selected.allSatisfy(\.enabled), for: Set(selected.map(\.slug)))
        }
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

#Preview("Key commands (invisible)") {
    ShellKeyCommands(model: ShellPreview.model())
}
