// DesignTokens+TableFilter — sizes of the Excel-style header menu and its header button (D-106; mockup 07
// `PROPOSED TOKENS`, `.hmenu`, `.th-menu`, `.cl-*`, `.qr`, `.pop-row`).

import CoreGraphics

public extension DesignTokens.Metrics {
    /// The header menu (sort rows, condition, value checklist) and the button that opens it.
    enum HeaderMenu {
        /// `--hm-w` — the menu's width.
        public static let width: CGFloat = 284
        /// `.cl-list { max-height: 240px }` — the checklist's tallest height; a shorter list takes less.
        public static let listHeight: CGFloat = 240
        /// The shortest the checklist gets when the window leaves little room under the header: three rows.
        public static let minListHeight: CGFloat = 72
        /// `.fedit .cl-list { max-height: 168px }` — the checklist inside the Filter editor.
        public static let editorListHeight: CGFloat = 168
        /// `.mi`, `.cl-row` — one sort row or checklist row.
        public static let rowHeight: CGFloat = 24
        /// `.qr button` — a date quick range.
        public static let quickRangeHeight: CGFloat = 22
        /// `.popover { padding: 6px }` — the menu's inner padding and its rows' side padding.
        public static let padding: CGFloat = 6
        /// `.pop-row > label { width: 62px }` — "Condition", "From", "To".
        public static let labelWidth: CGFloat = 62
        /// `.pop-row select.is-narrow { width: 96px }` — the operator popup beside a value field.
        public static let operatorWidth: CGFloat = 96
        /// `.cb` — a checklist tick box, and its glyph.
        public static let checkboxSize: CGFloat = 14
        public static let checkGlyph: CGFloat = 10
        /// `.th-menu` — the header button, and its glyph.
        public static let buttonSize: CGFloat = 18
        public static let buttonGlyph: CGFloat = 10
        /// From the header cell's bottom edge to the menu's top edge: the menu never covers its own header.
        public static let gap: CGFloat = 2
        /// The keyboard highlight's outline on a menu row or a quick range (otherwise a hairline).
        public static let highlightStroke: CGFloat = 2
        /// How long the value search waits after a keystroke before asking the table for values again.
        public static let searchDebounce: Duration = .milliseconds(150)
    }
}
