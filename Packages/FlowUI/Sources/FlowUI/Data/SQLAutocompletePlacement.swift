// SQLAutocompletePlacement — where the SQL editor's suggestion list goes (DESIGN §8, §10): directly below the caret
// line with its left edge at the caret, clamped inside the container; above the line only when there is not enough
// room below and more room above. It never covers the line being edited and never runs past the container: when
// neither side holds every row, the rows are capped to what fits on the roomier side and the list scrolls.
//
// UI pass 2026-11-04: in the panel editor sheet the list used to flip above the first line and then be clamped to
// the window's top margin, so it covered the caret line and the Title field and its first row was cut off.
// UIKit-free, so it is tested on macOS.

import CoreGraphics

enum SQLAutocompletePlacement {
    enum Direction: Equatable {
        case below
        case above
    }

    struct Placement: Equatable {
        /// The popover's frame in the container's coordinate space.
        var frame: CGRect
        var direction: Direction
        /// Rows shown before the list scrolls.
        var visibleRows: Int
    }

    /// Popover metrics that do not depend on the caret.
    struct Metrics: Equatable {
        /// The popover's width.
        var width: CGFloat
        /// Everything but the rows: header, list padding, divider and key hints.
        var chromeHeight: CGFloat
        var rowHeight: CGFloat
        /// The most rows shown before the list scrolls.
        var maxRows: Int
        /// Gap between the caret line and the popover.
        var gap: CGFloat
        /// Minimum gap to the container's edges.
        var margin: CGFloat
    }

    /// - Parameters:
    ///   - caret: the caret rect, in the container's coordinate space.
    ///   - itemCount: the suggestions.
    ///   - metrics: the popover's size and spacing.
    ///   - container: the area the popover must stay inside (the window less its safe area).
    static func place(caret: CGRect, itemCount: Int, metrics: Metrics, container: CGRect) -> Placement {
        let wanted = min(max(itemCount, 0), metrics.maxRows)
        let below = container.maxY - metrics.margin - (caret.maxY + metrics.gap)
        let above = (caret.minY - metrics.gap) - (container.minY + metrics.margin)
        let direction: Direction = if height(rows: wanted, metrics) <= below {
            .below
        } else if height(rows: wanted, metrics) <= above || above > below {
            .above
        } else {
            .below
        }
        let room = direction == .below ? below : above
        let rows = min(wanted, max(1, Int(((room - metrics.chromeHeight) / metrics.rowHeight).rounded(.down))))
        let shown = wanted == 0 ? 0 : rows
        let height = height(rows: shown, metrics)
        let y = direction == .below ? caret.maxY + metrics.gap : caret.minY - metrics.gap - height
        return Placement(
            frame: CGRect(
                x: originX(caret: caret, metrics: metrics, container: container),
                y: y,
                width: metrics.width,
                height: height
            ),
            direction: direction,
            visibleRows: shown
        )
    }

    /// The caret's whole line, in the text view's coordinates: the caret's x, and the vertical extent of the caret
    /// united with the line's own rect (`line`, the text input's rect for the line around the caret), at least
    /// `minimumHeight` (the font's line height) tall. `caretRect(for:)` at the end of the text can come back with
    /// no height or a height short of the line; anchoring the list to that put its top on the caret line instead of
    /// under it. A `line` that does not touch the caret (a wrong tokenizer answer) or is not finite is ignored.
    static func caretLine(caret: CGRect, line: CGRect?, minimumHeight: CGFloat) -> CGRect {
        let caret = caret.standardized
        var minY = caret.minY
        var maxY = caret.maxY
        if let line = line?.standardized, isFinite(line), line.height > 0,
           caret.minY >= line.minY - 1, caret.minY <= line.maxY + 1
        {
            minY = min(minY, line.minY)
            maxY = max(maxY, line.maxY)
        }
        maxY = max(maxY, minY + minimumHeight)
        return CGRect(x: caret.minX, y: minY, width: caret.width, height: maxY - minY)
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite
    }

    private static func height(rows: Int, _ metrics: Metrics) -> CGFloat {
        metrics.chromeHeight + CGFloat(rows) * metrics.rowHeight
    }

    /// The caret's x, kept inside the container; a container narrower than the popover pins it to the leading margin.
    private static func originX(caret: CGRect, metrics: Metrics, container: CGRect) -> CGFloat {
        let lowest = container.minX + metrics.margin
        let highest = container.maxX - metrics.margin - metrics.width
        return max(lowest, min(caret.minX, highest))
    }
}
