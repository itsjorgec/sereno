// CanvasController+Editing — inline rename (double-click the name or ⌘L; ↩ commits, ⎋ cancels, blur
// commits) and the footer note editor ("Add note"), as a `UITextField` over the node (DESIGN §5, §6).

#if canImport(UIKit)
    import FlowEngine
    import UIKit

    /// A one-line field placed over a node's name or footer, following pan and zoom.
    @MainActor
    final class CanvasInlineEditor: NSObject, UITextFieldDelegate {
        enum Target {
            case name
            case note
        }

        let slug: Slug
        let target: Target
        let original: String
        let field = CanvasInlineTextField()
        private weak var controller: CanvasController?
        private var finished = false

        init(controller: CanvasController, slug: Slug, target: Target, text: String) {
            self.controller = controller
            self.slug = slug
            self.target = target
            original = text
            super.init()
            field.text = text
            field.delegate = self
            field.borderStyle = .none
            field.backgroundColor = CanvasPalette.surface
            field.textColor = target == .name ? CanvasPalette.textPrimary : CanvasPalette.textSecondary
            field.layer.cornerRadius = 3
            field.layer.borderWidth = 2
            field.layer.borderColor = CanvasPalette.accent.cgColor
            field.placeholder = target == .note ? "Add a note" : nil
            field.accessibilityLabel = target == .name ? "Action name" : "Note"
            field.onEscape = { [weak self] in self?.finish(commit: false) }
        }

        /// Frame over the name (or footer) at the current zoom; the font scales with it (DESIGN §2.1).
        func reposition() {
            guard let controller, let frame = controller.renderer.nodeFrame(slug) else {
                finish(commit: false)
                return
            }
            let viewport = controller.renderer.viewport
            let local = switch target {
            case .name:
                CGRect(
                    x: NodeMetrics.titleLeft - 2, y: 10,
                    width: NodeMetrics.badgeLeft - NodeMetrics.gap - NodeMetrics.titleLeft + 4,
                    height: NodeMetrics.nameLineHeight + 4
                )
            case .note:
                CGRect(
                    x: NodeMetrics.contentLeft - 2, y: CanvasGeometry.nodeMinHeight + 2,
                    width: CanvasGeometry.nodeWidth - NodeMetrics.contentLeft - NodeMetrics.paddingX + 4,
                    height: NodeMetrics.subtitleLineHeight + 4
                )
            }
            let rect = local.offsetBy(dx: frame.minX, dy: frame.minY).applying(viewport.transform)
            let size = (target == .name ? NodeMetrics.nameSize : NodeMetrics.subtitleSize) * viewport.scale
            field.font = target == .name
                ? .systemFont(ofSize: max(size, 6), weight: .semibold)
                : .systemFont(ofSize: max(size, 6))
            field.frame = rect.integral
        }

        func begin(in view: UIView) {
            view.addSubview(field)
            reposition()
            field.becomeFirstResponder()
            field.selectAll(nil)
        }

        func textFieldShouldReturn(_: UITextField) -> Bool {
            finish(commit: true)
            return false
        }

        func textFieldDidEndEditing(_: UITextField) {
            finish(commit: true)
        }

        /// ↩ and blur commit, ⎋ cancels (DESIGN §5).
        func finish(commit: Bool) {
            guard !finished else { return }
            finished = true
            let text = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            field.delegate = nil
            field.removeFromSuperview()
            controller?.inlineEditorDidFinish(self, commit: commit, text: text)
        }
    }

    /// A text field that reports ⎋ (UIKit has no delegate hook for it).
    final class CanvasInlineTextField: UITextField {
        var onEscape: (() -> Void)?

        override var keyCommands: [UIKeyCommand]? {
            let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))
            escape.wantsPriorityOverSystemBehavior = true
            return [escape]
        }

        @objc private func escape() {
            onEscape?()
        }

        override func textRect(forBounds bounds: CGRect) -> CGRect {
            bounds.insetBy(dx: 3, dy: 0)
        }

        override func editingRect(forBounds bounds: CGRect) -> CGRect {
            bounds.insetBy(dx: 3, dy: 0)
        }
    }

    extension CanvasController {
        /// Double-click the name or ⌘L (DESIGN §5).
        func beginRename(_ slug: Slug) {
            guard let action = flow.action(slug) else { return }
            beginInlineEditor(slug: slug, target: .name, text: action.name)
        }

        /// "Add note" (DESIGN §6): the footer becomes editable.
        func beginNoteEditing(_ slug: Slug) {
            guard let action = flow.action(slug) else { return }
            beginInlineEditor(slug: slug, target: .note, text: action.notes)
        }

        private func beginInlineEditor(slug: Slug, target: CanvasInlineEditor.Target, text: String) {
            commitInlineEditor()
            if selection != [slug] {
                select([slug])
            }
            let editor = CanvasInlineEditor(controller: self, slug: slug, target: target, text: text)
            inlineEditor = editor
            editor.begin(in: containerView.canvasArea)
        }

        func commitInlineEditor() {
            inlineEditor?.finish(commit: true)
        }

        func cancelInlineEditor() {
            inlineEditor?.finish(commit: false)
        }

        func inlineEditorDidFinish(_ editor: CanvasInlineEditor, commit: Bool, text: String) {
            guard inlineEditor === editor else { return }
            inlineEditor = nil
            containerView.becomeFirstResponder()
            guard commit, text != editor.original else { return }
            switch editor.target {
            case .name:
                if !text.isEmpty {
                    host.rename(editor.slug, to: text)
                }
            case .note:
                host.setNotes(editor.slug, to: text)
            }
        }
    }
#endif
