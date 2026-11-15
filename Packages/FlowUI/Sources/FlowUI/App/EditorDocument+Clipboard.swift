// EditorDocument+Clipboard — ⌘C / ⌘X / ⌘V as export-format JSON (D-09, DESIGN §5, ADR 0027 §2).

import CoreGraphics
import FlowEngine
import FlowFormat
import Foundation

public extension EditorDocument {
    /// Puts `slugs` (and the edges among them) on the clipboard as a fragment; `cut` then deletes them,
    /// reconnecting through (`mockups/01-canvas.html`: cut = copy + ⌫). Returns whether anything was copied.
    @discardableResult
    func copy(_ slugs: Set<Slug>, cut: Bool) -> Bool {
        let fragment = redacted(ClipboardFragment(copying: slugs, from: flow))
        guard !fragment.actions.isEmpty else { return false }
        do {
            clipboard.string = try fragment.encoded()
        } catch {
            Self.logger.error("copy failed: \(String(describing: error), privacy: .public)")
            return false
        }
        if cut {
            deleteActions(slugs, reconnecting: true)
        }
        return true
    }

    /// `fragment` through `SecretRedactor` with the credential names as references: a Flow copied out of Sereno is
    /// leaving it, so a token a user typed into a config (a literal `Authorization` header) becomes `•••` like in an
    /// export (ADR 0019), while `{{ credentials.x }}`, `$device.` refs and a webhook's `secret` naming a credential
    /// are untouched.
    func redacted(_ fragment: ClipboardFragment) -> ClipboardFragment {
        let redactor = SecretRedactor(referenceNames: credentialNames)
        var result = fragment
        result.actions = fragment.actions.map { entry in
            var copy = entry
            copy.name = redactor.redact(entry.name)
            copy.notes = entry.notes.map(redactor.redact)
            copy.config = redactor.redact(.object(entry.config)).objectValue ?? [:]
            return copy
        }
        return result
    }

    /// Pastes the clipboard at `canvasPoint` (the fragment's top-left lands there), or 24 pt down-right of the
    /// copied positions when `nil`. Non-JSON or foreign JSON does nothing (D-09). Returns the pasted slugs.
    @discardableResult
    func paste(at canvasPoint: CGPoint?) -> [Slug] {
        guard let text = clipboard.string else { return [] }
        return paste(text, at: canvasPoint)
    }

    /// Pastes `text` (a full export or a fragment); see ``paste(at:)``.
    @discardableResult
    func paste(_ text: String, at canvasPoint: CGPoint?) -> [Slug] {
        guard let fragment = ClipboardFragment.decode(text) else { return [] }
        let origin = canvasPoint.map { Point(x: Double($0.x), y: Double($0.y)) }
        let (next, pasted) = flow.pasting(fragment, at: origin)
        guard !pasted.isEmpty else { return [] }
        commit(next)
        setSelection(Set(pasted))
        return pasted
    }
}
