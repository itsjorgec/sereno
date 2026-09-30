// TemplateEditorState — the UIKit-free core of the template editor: raw text, selection, pills, the one pill
// being edited in place, and the edits that autocomplete and the sample-event tree apply (DESIGN §8, D-14).

import FlowEngine

/// A replacement in the raw template: `range` becomes `replacement`, and the caret lands at `caret` (all UTF-16
/// offsets into the raw source, ADR 0022 §3).
public struct TemplateEdit: Sendable, Hashable {
    public var range: SourceRange
    public var replacement: String
    /// The raw caret offset after the edit.
    public var caret: Int

    public init(range: SourceRange, replacement: String, caret: Int) {
        self.range = range
        self.replacement = replacement
        self.caret = caret
    }

    /// `raw` with the edit applied.
    public func applied(to raw: String) -> String {
        let units = Array(raw.utf16)
        let start = min(max(range.start, 0), units.count)
        let end = min(max(range.end, start), units.count)
        return String(
            decoding: Array(units[..<start]) + Array(replacement.utf16) + Array(units[end...]),
            as: UTF16.self
        )
    }
}

/// Finds the `{{` a caret is typing in (DESIGN §8 "opens when `{{` is typed").
public enum TemplateRegion {
    /// The offset of the last `{{` before `caret` with no `}}` after it (before the caret), or `nil`.
    public static func openDelimiter(in raw: String, caret: Int) -> Int? {
        openDelimiter(in: Array(raw.utf16), caret: caret)
    }

    static func openDelimiter(in units: [UInt16], caret: Int) -> Int? {
        let caret = min(max(caret, 0), units.count)
        var index = caret - 2
        while index >= 0 {
            if units[index] == brace.close, units[index + 1] == brace.close, index + 2 <= caret {
                return nil
            }
            if units[index] == brace.open, units[index + 1] == brace.open {
                return index
            }
            index -= 1
        }
        return nil
    }

    private static let brace = (open: "{".utf16.first ?? 0, close: "}".utf16.first ?? 0)
}

/// The editor's model: what is typed, where the caret is, which pill (if any) is open for editing, and the
/// display mapping (DESIGN §8, D-14). The UIKit text view renders ``map`` and reports edits back.
public struct TemplateEditorState: Sendable, Hashable {
    /// The raw template, the value of the editor's `Binding<String>`.
    public private(set) var raw: String
    /// The selection in raw UTF-16 offsets; `start == end` is a caret.
    public private(set) var selection: SourceRange
    /// The start of the pill shown as raw text for editing (typed `{{`, or a double-click), if any.
    public private(set) var expandedStart: Int?
    /// The context pills are validated and resolved against.
    public private(set) var context: TemplateContext
    /// The runs of ``raw``.
    public private(set) var segments: [PillSegment]
    /// The raw ↔ display mapping of ``segments`` with ``expandedStart`` open.
    public private(set) var map: PillLayoutMap

    public init(raw: String = "", context: TemplateContext = .empty) {
        self.raw = raw
        self.context = context
        let end = raw.utf16.count
        selection = SourceRange(start: end, end: end)
        segments = []
        map = PillLayoutMap(segments: [])
        refresh()
    }

    /// The display string (pills as U+FFFC).
    public var displayText: String {
        map.displayText(of: raw)
    }

    /// The selection in display offsets.
    public var displaySelection: SourceRange {
        map.displayRange(forRaw: selection)
    }

    /// Every issue of every pill.
    public var issues: [TemplateIssue] {
        segments.flatMap { $0.pill?.issues ?? [] }
    }

    /// Whether any pill fails to parse (the editor's error hairline).
    public var hasSyntaxError: Bool {
        issues.contains { $0.severity == .error }
    }

    // MARK: - Updates

    /// Replaces the context (new samples or a changed graph) and restyles the pills.
    public mutating func setContext(_ context: TemplateContext) {
        guard context != self.context else { return }
        self.context = context
        refresh()
    }

    /// Replaces the whole text from outside (the binding changed): every pill collapses, caret at the end.
    public mutating func replaceAll(with raw: String) {
        self.raw = raw
        let end = raw.utf16.count
        selection = SourceRange(start: end, end: end)
        expandedStart = nil
        refresh()
    }

    /// Takes the text and selection after the text view edited itself (typing, ⌫, paste, IME). A `{{` just
    /// typed before the caret opens that pill for editing, so the autocomplete can run inside it.
    public mutating func reconcile(raw newRaw: String, selection newSelection: SourceRange) {
        let edited = newRaw != raw
        raw = newRaw
        selection = clamped(newSelection)
        if edited, expandedStart == nil, selection.start == selection.end, selection.start >= 2 {
            let units = Array(raw.utf16)
            let caret = selection.start
            if units[caret - 2] == Self.braceOpen, units[caret - 1] == Self.braceOpen {
                expandedStart = caret - 2
            }
        }
        refresh()
    }

    /// Moves the selection (click, arrows). Leaving the open pill collapses it.
    public mutating func select(_ newSelection: SourceRange) {
        selection = clamped(newSelection)
        refresh()
    }

    /// Opens the collapsed pill starting at raw offset `start` for editing, caret after its expression
    /// (double-click, DESIGN §8).
    public mutating func expand(pillAt start: Int) {
        guard let pill = segments.lazy.compactMap(\.pill).first(where: { $0.range.start == start }) else { return }
        let units = Array(raw.utf16)
        var caret = pill.isTerminated ? pill.range.end - 2 : pill.range.end
        while caret > pill.range.start + 2, units[caret - 1] == Self.space {
            caret -= 1
        }
        expandedStart = start
        selection = SourceRange(start: caret, end: caret)
        refresh()
    }

    /// Collapses the open pill (⎋, blur).
    public mutating func collapse() {
        guard expandedStart != nil else { return }
        expandedStart = nil
        refresh()
    }

    /// Applies an autocomplete or insertion edit; the open pill stays open while the caret is inside it.
    public mutating func apply(_ edit: TemplateEdit) {
        raw = edit.applied(to: raw)
        selection = clamped(SourceRange(start: edit.caret, end: edit.caret))
        if expandedStart == nil, let open = TemplateRegion.openDelimiter(in: raw, caret: edit.caret) {
            expandedStart = open
        }
        refresh()
    }

    /// The edit that inserts a reference to `path` at the selection (DESIGN §8 "Sample event": clicking a key
    /// inserts `{{ path }}`): just the path when the caret is already inside `{{ … `, else `{{ path }}`.
    public func insertion(of path: String) -> TemplateEdit {
        let inside = TemplateRegion.openDelimiter(in: raw, caret: selection.start) != nil
        let text = inside ? path : "{{ \(path) }}"
        return TemplateEdit(range: selection, replacement: text, caret: selection.start + text.utf16.count)
    }

    // MARK: - Helpers

    private static let braceOpen = "{".utf16.first ?? 0
    private static let space = " ".utf16.first ?? 0

    private func clamped(_ range: SourceRange) -> SourceRange {
        let length = raw.utf16.count
        let start = min(max(range.start, 0), length)
        return SourceRange(start: start, end: min(max(range.end, start), length))
    }

    private mutating func refresh() {
        segments = PillSegmenter.segments(of: raw, context: context)
        if let start = expandedStart {
            let pill = segments.lazy.compactMap(\.pill).first { $0.range.start == start }
            if let pill, Self.keepsOpen(pill, selection) {
                expandedStart = start
            } else {
                expandedStart = nil
            }
        }
        map = PillLayoutMap(segments: segments, expandedStart: expandedStart)
        if expandedStart == nil {
            // A caret can never sit inside a collapsed pill (D-14): it moves to the nearer edge; a range grows
            // to cover every pill it touches.
            if selection.start == selection.end {
                let caret = nearestStop(selection.start)
                selection = SourceRange(start: caret, end: caret)
            } else {
                selection = map.rawRange(forDisplay: map.displayRange(forRaw: selection))
            }
        }
    }

    private func nearestStop(_ offset: Int) -> Int {
        guard let pill = map.pills.first(where: { $0.range.start < offset && offset < $0.range.end }) else {
            return offset
        }
        return offset - pill.range.start <= pill.range.end - offset ? pill.range.start : pill.range.end
    }

    /// An open pill stays open while the selection is inside it; at its very end only while it is unclosed.
    static func keepsOpen(_ pill: Pill, _ selection: SourceRange) -> Bool {
        let inside: (Int) -> Bool = { offset in
            pill.range.start < offset && (offset < pill.range.end || (offset == pill.range.end && !pill.isTerminated))
        }
        return inside(selection.start) && inside(selection.end)
    }
}
