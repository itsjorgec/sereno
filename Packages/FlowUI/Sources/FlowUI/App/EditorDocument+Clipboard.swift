// EditorDocument+Clipboard — ⌘C / ⌘X / ⌘V as export-format JSON (D-09, DESIGN §5, ADR 0027 §2).

import CoreGraphics
import FlowEngine
import Foundation

public extension EditorDocument {
    /// Puts `slugs` (and the edges among them) on the clipboard as a fragment; `cut` then deletes them,
    /// reconnecting through (`mockups/01-canvas.html`: cut = copy + ⌫). Returns whether anything was copied.
    @discardableResult
    func copy(_ slugs: Set<Slug>, cut: Bool) -> Bool {
        let fragment = ClipboardFragment(copying: slugs, from: flow)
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
