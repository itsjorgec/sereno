// SQLAutocompletePlacementTests — the SQL suggestion list sits below the caret line, flips above only without room
// below, stays inside the container and caps its rows rather than covering the line (UI pass 2026-11-04: in the
// panel editor sheet it covered the first line and the Title field, its first row cut off).

import CoreGraphics
@testable import FlowUI
import Testing

@Suite("SQL autocomplete placement")
struct SQLAutocompletePlacementTests {
    private let metrics = SQLAutocompletePlacement.Metrics(
        width: 320, chromeHeight: 60, rowHeight: 28, maxRows: 10, gap: 4, margin: 8
    )
    /// Ten rows: 60 + 280.
    private let fullHeight: CGFloat = 340
    private let window = CGRect(x: 0, y: 0, width: 1200, height: 800)

    private func caret(x: CGFloat = 100, y: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: 2, height: 16)
    }

    @Test("with room below, the list opens directly under the caret line, left edge at the caret")
    func roomBelow() {
        let caret = caret(y: 100)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 30, metrics: metrics, container: window)
        #expect(placement.direction == .below)
        #expect(placement.frame == CGRect(x: 100, y: caret.maxY + 4, width: 320, height: fullHeight))
        #expect(placement.visibleRows == 10)
        #expect(placement.frame.minY > caret.maxY)
    }

    @Test("the first line of a sheet near the top opens below (the panel editor and the Data query bar)")
    func firstLineOpensBelow() {
        let sheet = CGRect(x: 0, y: 0, width: 720, height: 720)
        let caret = caret(x: 140, y: 90)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 30, metrics: metrics, container: sheet)
        #expect(placement.direction == .below)
        #expect(placement.frame.minY >= caret.maxY)
        #expect(placement.frame.maxY <= sheet.maxY - 8)
    }

    @Test("without room below, the list flips above and its bottom sits over the caret line, not on it")
    func flipsAbove() {
        let caret = caret(y: 700)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 30, metrics: metrics, container: window)
        #expect(placement.direction == .above)
        #expect(placement.frame.maxY == caret.minY - 4)
        #expect(placement.frame.height == fullHeight)
        #expect(placement.frame.minY >= window.minY + 8)
    }

    @Test("near the right edge the list is clamped inside the container")
    func clampedRight() {
        let caret = caret(x: 1150, y: 100)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 5, metrics: metrics, container: window)
        #expect(placement.frame.maxX == window.maxX - 8)
        #expect(placement.frame.minX < caret.minX)
    }

    @Test("near the left edge of an offset container the list keeps the leading margin")
    func clampedLeft() {
        let container = CGRect(x: 50, y: 30, width: 600, height: 700)
        let placement = SQLAutocompletePlacement.place(
            caret: caret(x: 52, y: 100), itemCount: 5, metrics: metrics, container: container
        )
        #expect(placement.frame.minX == 58)
    }

    @Test("a tall list with room on neither side is capped to the roomier side and never covers the line")
    func tallListCapped() {
        let short = CGRect(x: 0, y: 0, width: 800, height: 420)
        let caret = caret(y: 150)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 30, metrics: metrics, container: short)
        // Below: 420 − 8 − 170 = 242 pt; above: 146 − 8 = 138 pt. Below wins: (242 − 60) / 28 = 6 rows.
        #expect(placement.direction == .below)
        #expect(placement.visibleRows == 6)
        #expect(placement.frame.minY == caret.maxY + 4)
        #expect(placement.frame.maxY <= short.maxY - 8)
    }

    @Test("capped above, the list stays clear of the top edge and of the caret line")
    func tallListCappedAbove() {
        let short = CGRect(x: 0, y: 0, width: 800, height: 420)
        let caret = caret(y: 300)
        let placement = SQLAutocompletePlacement.place(caret: caret, itemCount: 30, metrics: metrics, container: short)
        // Below: 420 − 8 − 320 = 92 pt; above: 296 − 8 = 288 pt. Above wins: (288 − 60) / 28 = 8 rows.
        #expect(placement.direction == .above)
        #expect(placement.visibleRows == 8)
        #expect(placement.frame.maxY == caret.minY - 4)
        #expect(placement.frame.minY >= short.minY + 8)
    }

    @Test("a short list uses its own row count")
    func shortList() {
        let placement = SQLAutocompletePlacement.place(
            caret: caret(y: 100), itemCount: 3, metrics: metrics, container: window
        )
        #expect(placement.visibleRows == 3)
        #expect(placement.frame.height == CGFloat(60 + 3 * 28))
    }

    @Test("no items shows only the chrome")
    func empty() {
        let placement = SQLAutocompletePlacement.place(
            caret: caret(y: 100), itemCount: 0, metrics: metrics, container: window
        )
        #expect(placement.visibleRows == 0)
        #expect(placement.frame.height == 60)
    }

    // MARK: The list never sits on the caret line

    private static let carets: [CGFloat] = [12, 40, 90, 150, 290, 300, 420, 560, 700, 770]

    @Test("placed below, the list's top is at or under the caret line's bottom", arguments: carets)
    func belowNeverCoversLine(caretY: CGFloat) {
        let caret = caret(y: caretY)
        for count in [0, 1, 3, 10, 30] {
            let placement = SQLAutocompletePlacement.place(
                caret: caret, itemCount: count, metrics: metrics, container: window
            )
            if placement.direction == .below {
                #expect(placement.frame.minY >= caret.maxY)
                #expect(placement.frame.minY == caret.maxY + metrics.gap)
            }
        }
    }

    @Test("placed above, the list's bottom is at or over the caret line's top", arguments: carets)
    func aboveNeverCoversLine(caretY: CGFloat) {
        let caret = caret(y: caretY)
        for count in [0, 1, 3, 10, 30] {
            let placement = SQLAutocompletePlacement.place(
                caret: caret, itemCount: count, metrics: metrics, container: window
            )
            if placement.direction == .above {
                #expect(placement.frame.maxY <= caret.minY)
                #expect(placement.frame.maxY == caret.minY - metrics.gap)
            }
        }
    }

    @Test("the first line of the panel editor's SQL field opens under the line, not on it (2026-11-04 screenshot)")
    func panelEditorFirstLine() {
        // Window points from the screenshot: editor top 290, 4 pt inset, a 15 pt line. The caret rect came back
        // with no height at the top of the line; the anchor is the whole line.
        let bare = CGRect(x: 360, y: 294, width: 2, height: 0)
        let line = CGRect(x: 294, y: 294, width: 66, height: 15)
        let anchor = SQLAutocompletePlacement.caretLine(caret: bare, line: line, minimumHeight: 15)
        let placement = SQLAutocompletePlacement.place(
            caret: anchor, itemCount: 30, metrics: metrics, container: window
        )
        #expect(placement.direction == .below)
        #expect(placement.frame.minY == 313)
        #expect(placement.frame.minY >= line.maxY)
        #expect(placement.frame.minX == 360)
    }

    // MARK: Caret line

    @Test("a full-height caret is its own line")
    func caretLineFullHeight() {
        let caret = CGRect(x: 80, y: 4, width: 2, height: 15)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: caret, minimumHeight: 15) == caret)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: nil, minimumHeight: 15) == caret)
    }

    @Test("a zero-height caret takes the line's vertical extent and keeps its own x")
    func caretLineZeroHeight() {
        let rect = SQLAutocompletePlacement.caretLine(
            caret: CGRect(x: 80, y: 4, width: 2, height: 0),
            line: CGRect(x: 4, y: 4, width: 76, height: 15),
            minimumHeight: 15
        )
        #expect(rect == CGRect(x: 80, y: 4, width: 2, height: 15))
    }

    @Test("a short caret inside a taller line grows to the line")
    func caretLineShort() {
        let rect = SQLAutocompletePlacement.caretLine(
            caret: CGRect(x: 80, y: 6, width: 2, height: 10),
            line: CGRect(x: 4, y: 4, width: 76, height: 15),
            minimumHeight: 15
        )
        #expect(rect.minY == 4)
        #expect(rect.maxY == 19)
        #expect(rect.minX == 80)
    }

    @Test("without a line rect, the caret is at least one font line tall")
    func caretLineMinimum() {
        let rect = SQLAutocompletePlacement.caretLine(
            caret: CGRect(x: 80, y: 4, width: 2, height: 0), line: nil, minimumHeight: 15
        )
        #expect(rect == CGRect(x: 80, y: 4, width: 2, height: 15))
    }

    @Test("a line rect that does not touch the caret, or is not finite, is ignored")
    func caretLineIgnoresStrayLine() {
        let caret = CGRect(x: 80, y: 40, width: 2, height: 15)
        let far = CGRect(x: 4, y: 4, width: 76, height: 15)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: far, minimumHeight: 15) == caret)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: .null, minimumHeight: 15) == caret)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: .infinite, minimumHeight: 15) == caret)
        #expect(SQLAutocompletePlacement.caretLine(caret: caret, line: .zero, minimumHeight: 15) == caret)
    }
}
