// GridGeometryTests — the dashboard grid's pure math (D-64): frames to points for a width and column count, the
// nearest cell to a point, move and resize targets from a pointer translation, and the live rectangle.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard grid geometry")
struct GridGeometryTests {
    /// 12 columns of 50 pt with a 12 pt gutter: column pitch 62, row pitch 72.
    private let geometry = GridGeometry(width: 12 * 50 + 11 * 12, columns: 12, rowHeight: 60, gutter: 12)

    @Test("The default tokens are a 60 pt row and the sp3 gutter")
    func defaults() {
        let geometry = GridGeometry(width: 732, columns: 12)
        #expect(geometry.rowHeight == DesignTokens.Metrics.dashboardRowHeight)
        #expect(geometry.gutter == DesignTokens.Spacing.sp3)
    }

    @Test("Column width and pitches derive from the width and the column count")
    func pitches() {
        #expect(geometry.columnWidth == 50)
        #expect(geometry.columnPitch == 62)
        #expect(geometry.rowPitch == 72)
        let six = GridGeometry(width: 6 * 50 + 5 * 12, columns: 6, rowHeight: 60, gutter: 12)
        #expect(six.columnWidth == 50)
        #expect(GridGeometry(width: 10, columns: 12).columnWidth == 0)
    }

    @Test("A frame maps to cells plus the gutters inside it")
    func rects() {
        #expect(geometry.rect(for: GridFrame(x: 0, y: 0, width: 6, height: 4)) == CGRect(
            x: 0,
            y: 0,
            width: 360,
            height: 276
        ))
        #expect(geometry.rect(for: GridFrame(x: 6, y: 4, width: 2, height: 2))
            == CGRect(x: 372, y: 288, width: 112, height: 132))
        #expect(geometry.rect(for: GridFrame(x: 0, y: 0, width: 12, height: 2)).width == geometry.width)
    }

    @Test("The content height covers the lowest frame, zero when empty")
    func contentHeight() {
        let frames = [GridFrame(x: 0, y: 0, width: 6, height: 4), GridFrame(x: 6, y: 4, width: 6, height: 4)]
        #expect(geometry.contentHeight(for: frames) == CGFloat(8 * 60 + 7 * 12))
        #expect(geometry.contentHeight(for: [GridFrame]()) == 0)
    }

    @Test("The nearest cell rounds to the closest top-left corner and clamps to the grid")
    func nearestCell() {
        #expect(geometry.nearestCell(to: CGPoint(x: 100, y: 40)) == (2, 1))
        #expect(geometry.nearestCell(to: CGPoint(x: 30, y: 35)) == (0, 0))
        #expect(geometry.nearestCell(to: CGPoint(x: -500, y: -500)) == (0, 0))
        #expect(geometry.nearestCell(to: CGPoint(x: 5000, y: 720)) == (11, 10))
    }

    @Test("A move snaps the dragged top-left to a cell and keeps the panel inside the columns")
    func moveTarget() {
        let origin = GridFrame(x: 0, y: 0, width: 6, height: 4)
        #expect(geometry.moveTarget(from: origin, translation: CGSize(width: 130, height: 150))
            == GridFrame(x: 2, y: 2, width: 6, height: 4))
        #expect(geometry.moveTarget(from: origin, translation: CGSize(width: 30, height: 35)) == origin)
        #expect(geometry.moveTarget(from: origin, translation: CGSize(width: 2000, height: 0))
            == GridFrame(x: 6, y: 0, width: 6, height: 4))
        let moved = GridFrame(x: 4, y: 3, width: 4, height: 2)
        #expect(geometry.moveTarget(from: moved, translation: CGSize(width: -2000, height: -2000))
            == GridFrame(x: 0, y: 0, width: 4, height: 2))
    }

    @Test("A resize steps in whole cells, stays at least 2×2 and inside the columns")
    func resizeTarget() {
        let origin = GridFrame(x: 0, y: 0, width: 6, height: 4)
        #expect(geometry.resizeTarget(from: origin, translation: CGSize(width: 124, height: 144)) == (8, 6))
        #expect(geometry.resizeTarget(from: origin, translation: CGSize(width: 20, height: -30)) == (6, 4))
        #expect(geometry.resizeTarget(from: origin, translation: CGSize(width: -2000, height: -2000)) == (2, 2))
        let right = GridFrame(x: 8, y: 0, width: 2, height: 2)
        #expect(geometry.resizeTarget(from: right, translation: CGSize(width: 2000, height: 0)) == (4, 2))
    }

    @Test("The live rectangle follows the pointer; a resize keeps its top-left and the minimum size")
    func liveRect() throws {
        let panel = Panel(frame: GridFrame(x: 1, y: 1, width: 4, height: 2), options: .defaults(for: .stat), sql: "")
        var move = try #require(GridDragSession(id: panel.id, kind: .move, panels: [panel]))
        move.update(translation: CGSize(width: 10, height: -5), panels: [panel], geometry: geometry)
        #expect(geometry.liveRect(for: move) == geometry.rect(for: panel.frame).offsetBy(dx: 10, dy: -5))

        var resize = try #require(GridDragSession(id: panel.id, kind: .resize, panels: [panel]))
        resize.update(translation: CGSize(width: -500, height: -500), panels: [panel], geometry: geometry)
        let minimum = geometry.rect(for: GridFrame(x: 1, y: 1, width: 2, height: 2))
        #expect(geometry.liveRect(for: resize) == minimum)
        resize.update(translation: CGSize(width: 5000, height: 10), panels: [panel], geometry: geometry)
        #expect(geometry.liveRect(for: resize).maxX == geometry.width)
    }
}
