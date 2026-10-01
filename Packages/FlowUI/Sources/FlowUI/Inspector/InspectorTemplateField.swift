// InspectorTemplateField — the template editor (#16) where UIKit exists, a monospace field on plain macOS
// (`swift build` / previews off Catalyst), and the per-field controllers the sample tree and the banner use.

import FlowEngine
import SwiftUI

/// One template field of the form.
struct InspectorTemplateField: View {
    let label: String
    @Binding var text: String
    let context: TemplateContext
    var isMultiline = false
    var placeholder: String?
    var isInvalid = false
    var controller: TemplateEditorController?

    var body: some View {
        #if canImport(UIKit)
            TemplateEditor(
                text: $text, context: context, isMultiline: isMultiline, placeholder: placeholder,
                isInvalid: isInvalid, controller: controller
            )
            .accessibilityLabel(label)
        #else
            TemplateFieldPlaceholder(label, text: $text, placeholder: placeholder ?? "")
        #endif
    }
}

/// The template editor controllers of one inspector, by field id, so the banner can focus a field and the
/// sample tree can insert into the focused one.
@MainActor
final class TemplateControllers {
    private var controllers: [String: TemplateEditorController] = [:]

    func controller(for id: String) -> TemplateEditorController {
        if let existing = controllers[id] {
            return existing
        }
        let created = TemplateEditorController()
        controllers[id] = created
        return created
    }

    /// The controller of the first template field whose id starts with `key` (`rules` → `rules[0].left`).
    func first(forKey key: String) -> TemplateEditorController? {
        controllers.keys.sorted().first { $0 == key || $0.hasPrefix(key + "[") || $0.hasPrefix(key + ".") }
            .flatMap { controllers[$0] }
    }
}

/// Inserts a sample-tree reference into the focused template field, or copies it (DESIGN §8 "Sample event").
/// Returns the toast text.
@MainActor
func insertSampleReference(_ reference: String, copy: @MainActor (String) -> Void) -> String {
    let path = SampleReference.path(of: reference)
    if let focused = TemplateEditorController.focused, focused.insert(path: path) {
        return "Inserted {{ \(path) }}"
    }
    copy("{{ \(path) }}")
    return "Copied {{ \(path) }} \u{2014} focus a template field to insert"
}

/// `{{ weather.body }}` → `weather.body`.
enum SampleReference {
    static func path(of reference: String) -> String {
        var text = reference.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("{{"), text.hasSuffix("}}") {
            text = String(text.dropFirst(2).dropLast(2))
        }
        return text.trimmingCharacters(in: .whitespaces)
    }
}
