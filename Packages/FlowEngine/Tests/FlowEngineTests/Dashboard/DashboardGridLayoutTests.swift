import FlowEngine
import Testing

@Suite("GridLayout (ADR 0031 §5, D-64)")
struct DashboardGridLayoutTests {
    // MARK: Checks and clamping

    @Test("Frame validity: bounds and the 2×2 minimum")
    func frameValidity() {
        #expect(GridLayout.isValid(frame(0, 0, 2, 2), columns: 12))
        #expect(GridLayout.isValid(frame(10, 7, 2, 2), columns: 12))
        #expect(!GridLayout.isValid(frame(11, 0, 2, 2), columns: 12))
        #expect(!GridLayout.isValid(frame(-1, 0, 2, 2), columns: 12))
        #expect(!GridLayout.isValid(frame(0, -1, 2, 2), columns: 12))
        #expect(!GridLayout.isValid(frame(0, 0, 1, 2), columns: 12))
        #expect(!GridLayout.isValid(frame(0, 0, 2, 1), columns: 12))
    }

    @Test("Layout validity: frames and overlaps")
    func layoutValidity() {
        #expect(GridLayout.isValid([], columns: 12))
        #expect(GridLayout.isValid([gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4)], columns: 12))
        #expect(!GridLayout.isValid([gridPanel(1, 0, 0, 6, 4), gridPanel(2, 5, 0, 6, 4)], columns: 12))
        #expect(!GridLayout.isValid([gridPanel(1, 0, 0, 1, 4)], columns: 12))
    }

    @Test("Collisions list the other panels sharing a cell, in array order")
    func collisions() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4), gridPanel(3, 0, 4, 12, 2)]
        #expect(GridLayout.collisions(of: frame(4, 2, 4, 4), in: panels) == [panelID(1), panelID(2), panelID(3)])
        #expect(GridLayout.collisions(of: frame(0, 0, 6, 4), in: panels, excluding: panelID(1)).isEmpty)
    }

    @Test("Clamping enforces 2×2, the column count and non-negative origins")
    func clamping() {
        #expect(GridLayout.clamped(frame(-3, -2, 1, 0), columns: 12) == frame(0, 0, 2, 2))
        #expect(GridLayout.clamped(frame(10, 0, 6, 4), columns: 12) == frame(6, 0, 6, 4))
        #expect(GridLayout.clamped(frame(0, 0, 20, 4), columns: 12) == frame(0, 0, 12, 4))
        #expect(GridLayout.clamped(frame(3, 0, 4, 4), columns: 1) == frame(0, 0, 2, 4))
    }

    // MARK: Float up

    @Test("Float up closes vertical gaps without changing x or array order")
    func floatUpGaps() {
        let panels = [gridPanel(1, 6, 9, 6, 4), gridPanel(2, 0, 3, 6, 4), gridPanel(3, 0, 20, 12, 2)]
        let result = GridLayout.floatUp(panels)
        #expect(result.map(\.id) == panels.map(\.id))
        #expect(result.frames == [frame(6, 0, 6, 4), frame(0, 0, 6, 4), frame(0, 4, 12, 2)])
    }

    @Test("Float up does not jump a panel over another one")
    func floatUpNoJump() {
        // A narrow panel under a wide one stays under it even though column 8 is free above.
        let panels = [gridPanel(1, 0, 0, 8, 4), gridPanel(2, 6, 4, 4, 2)]
        #expect(GridLayout.floatUp(panels).frames == panels.frames)
    }

    @Test("Float up resolves overlaps by pushing the later panel (y, then x, then position) down")
    func floatUpOverlaps() {
        let tie = [gridPanel(1, 2, 0, 4, 4), gridPanel(2, 0, 0, 4, 4)]
        #expect(GridLayout.floatUp(tie).frames == [frame(2, 4, 4, 4), frame(0, 0, 4, 4)])
        let same = [gridPanel(1, 0, 0, 4, 4), gridPanel(2, 0, 0, 4, 4)]
        #expect(GridLayout.floatUp(same).frames == [frame(0, 0, 4, 4), frame(0, 4, 4, 4)])
        // A cascade: the pushed panel lands on a third one, which moves below it in turn.
        let cascade = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 0, 2, 6, 4), gridPanel(3, 0, 6, 6, 2)]
        #expect(GridLayout.floatUp(cascade).frames == [frame(0, 0, 6, 4), frame(0, 4, 6, 4), frame(0, 8, 6, 2)])
    }

    @Test("Normalized clamps every frame, then floats up")
    func normalized() {
        let panels = [gridPanel(1, 11, 5, 1, 1), gridPanel(2, -2, 9, 20, 3)]
        let result = GridLayout.normalized(panels, columns: 12)
        #expect(result.frames == [frame(10, 0, 2, 2), frame(0, 2, 12, 3)])
        #expect(GridLayout.isValid(result, columns: 12))
    }

    // MARK: Place

    @Test("Dropping into empty space floats the panel up")
    func placeFloats() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4)]
        let result = GridLayout.place(panelID(1), at: frame(0, 10, 6, 4), in: panels, columns: 12)
        #expect(result.frames == panels.frames)
        let moved = GridLayout.place(panelID(1), at: frame(3, 0, 3, 2), in: panels, columns: 12)
        #expect(moved.frames == [frame(3, 0, 3, 2), frame(6, 0, 6, 4)])
    }

    @Test("Two panels sharing a row: dropping onto the neighbour pushes it down")
    func placeSharedRow() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4)]
        let right = GridLayout.place(panelID(1), at: frame(1, 0, 6, 4), in: panels, columns: 12)
        #expect(right.frames == [frame(1, 0, 6, 4), frame(6, 4, 6, 4)])
        let onto = GridLayout.place(panelID(2), at: frame(0, 0, 6, 4), in: panels, columns: 12)
        #expect(onto.frames == [frame(0, 4, 6, 4), frame(0, 0, 6, 4)])
        #expect(GridLayout.isValid(onto, columns: 12))
    }

    @Test("A full-width panel pushed down pushes the row under it, which does not jump back up")
    func placeFullWidth() {
        let panels = [gridPanel(1, 0, 0, 12, 4), gridPanel(2, 0, 4, 6, 4), gridPanel(3, 6, 4, 6, 4)]
        let result = GridLayout.place(panelID(2), at: frame(0, 0, 6, 4), in: panels, columns: 12)
        #expect(result.frames == [frame(0, 4, 12, 4), frame(0, 0, 6, 4), frame(6, 8, 6, 4)])
        #expect(GridLayout.isValid(result, columns: 12))
        // Dropping the full-width panel below the row lets the row rise.
        let below = GridLayout.place(panelID(1), at: frame(0, 8, 12, 4), in: panels, columns: 12)
        #expect(below.frames == [frame(0, 4, 12, 4), frame(0, 0, 6, 4), frame(6, 0, 6, 4)])
    }

    @Test("Dragging a panel past the top of the one below swaps them")
    func placeSwapDown() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 0, 4, 6, 4)]
        let atTop = GridLayout.place(panelID(1), at: frame(0, 4, 6, 4), in: panels, columns: 12)
        #expect(atTop.frames == panels.frames)
        let past = GridLayout.place(panelID(1), at: frame(0, 5, 6, 4), in: panels, columns: 12)
        #expect(past.frames == [frame(0, 4, 6, 4), frame(0, 0, 6, 4)])
    }

    @Test("Place clamps the target and ignores unknown ids")
    func placeClampsAndUnknown() {
        let panels = [gridPanel(1, 0, 0, 6, 4)]
        #expect(GridLayout.place(panelID(1), at: frame(10, -3, 6, 1), in: panels, columns: 12).frames
            == [frame(6, 0, 6, 2)])
        #expect(GridLayout.place(panelID(7), at: frame(0, 0, 2, 2), in: panels, columns: 12) == panels)
    }

    // MARK: Resize

    @Test("Growing into a neighbour pushes it down; shrinking lets panels float up")
    func resizeCollisions() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4), gridPanel(3, 0, 4, 6, 2)]
        let wider = GridLayout.resize(panelID(1), width: 8, height: 4, in: panels, columns: 12)
        #expect(wider.frames == [frame(0, 0, 8, 4), frame(6, 4, 6, 4), frame(0, 4, 6, 2)])
        let shorter = GridLayout.resize(panelID(1), width: 6, height: 2, in: panels, columns: 12)
        #expect(shorter.frames == [frame(0, 0, 6, 2), frame(6, 0, 6, 4), frame(0, 2, 6, 2)])
    }

    @Test("Resize keeps the origin and clamps to 2×2 and the columns to the right")
    func resizeClamps() {
        let panels = [gridPanel(1, 6, 0, 4, 4)]
        #expect(GridLayout.resize(panelID(1), width: 20, height: 1, in: panels, columns: 12).frames
            == [frame(6, 0, 6, 2)])
        #expect(GridLayout.resize(panelID(1), width: 0, height: 9, in: panels, columns: 12).frames
            == [frame(6, 0, 2, 9)])
        #expect(GridLayout.resize(panelID(7), width: 2, height: 2, in: panels, columns: 12) == panels)
        // A panel too far right for the minimum width is shifted left.
        let edge = [gridPanel(2, 11, 0, 1, 2)]
        #expect(GridLayout.resize(panelID(2), width: 1, height: 2, in: edge, columns: 12).frames
            == [frame(10, 0, 2, 2)])
    }

    @Test("⇧-arrow deltas stop at the edges and at the minimum size")
    func resizeDeltas() {
        let panels = [gridPanel(1, 6, 0, 6, 4)]
        #expect(GridLayout.resize(panelID(1), dw: 1, dh: 0, in: panels, columns: 12) == panels)
        #expect(GridLayout.resize(panelID(1), dw: -1, dh: 1, in: panels, columns: 12).frames == [frame(6, 0, 5, 5)])
        let small = [gridPanel(1, 0, 0, 2, 2)]
        #expect(GridLayout.resize(panelID(1), dw: -1, dh: -1, in: small, columns: 12) == small)
        #expect(GridLayout.resize(panelID(7), dw: 1, dh: 1, in: small, columns: 12) == small)
    }

    // MARK: Keyboard moves

    @Test("Arrows at the edges change nothing")
    func moveEdges() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 6, 0, 6, 4)]
        #expect(GridLayout.move(panelID(1), dx: -1, dy: 0, in: panels, columns: 12) == panels)
        #expect(GridLayout.move(panelID(2), dx: 1, dy: 0, in: panels, columns: 12) == panels)
        #expect(GridLayout.move(panelID(1), dx: 0, dy: -1, in: panels, columns: 12) == panels)
        #expect(GridLayout.move(panelID(1), dx: 0, dy: 1, in: panels, columns: 12) == panels)
        #expect(GridLayout.move(panelID(7), dx: 0, dy: 1, in: panels, columns: 12) == panels)
    }

    @Test("Horizontal arrows move one column into free space")
    func moveSideways() {
        let panels = [gridPanel(1, 0, 0, 4, 4), gridPanel(2, 8, 0, 4, 4)]
        let result = GridLayout.move(panelID(1), dx: 1, dy: 0, in: panels, columns: 12)
        #expect(result.frames == [frame(1, 0, 4, 4), frame(8, 0, 4, 4)])
    }

    @Test("↓ swaps with the panel below; ↑ swaps back")
    func moveSwap() {
        let panels = [gridPanel(1, 0, 0, 6, 4), gridPanel(2, 0, 4, 6, 2)]
        let down = GridLayout.move(panelID(1), dx: 0, dy: 1, in: panels, columns: 12)
        #expect(down.frames == [frame(0, 2, 6, 4), frame(0, 0, 6, 2)])
        let up = GridLayout.move(panelID(1), dx: 0, dy: -1, in: down, columns: 12)
        #expect(up.frames == panels.frames)
    }

    @Test("↑ past a stack moves above the nearest panel, not the top one")
    func moveUpThroughStack() {
        let panels = [gridPanel(1, 0, 0, 6, 2), gridPanel(2, 0, 2, 6, 2), gridPanel(3, 0, 4, 6, 4)]
        let result = GridLayout.move(panelID(3), dx: 0, dy: -1, in: panels, columns: 12)
        #expect(result.frames == [frame(0, 0, 6, 2), frame(0, 6, 6, 2), frame(0, 2, 6, 4)])
    }

    // MARK: New panels

    @Test("The default frame is 6×4 at the first free spot, scanning rows")
    func defaultFrame() {
        #expect(GridLayout.defaultFrame(existing: [], columns: 12) == frame(0, 0, 6, 4))
        #expect(GridLayout.defaultFrame(existing: [gridPanel(1, 0, 0, 6, 4)], columns: 12) == frame(6, 0, 6, 4))
        #expect(GridLayout.defaultFrame(existing: [gridPanel(1, 0, 0, 12, 2)], columns: 12) == frame(0, 2, 6, 4))
        #expect(GridLayout.defaultFrame(existing: [gridPanel(1, 3, 0, 4, 2)], columns: 12) == frame(0, 2, 6, 4))
        let holeRight = [gridPanel(1, 0, 0, 12, 2), gridPanel(2, 0, 2, 6, 6)]
        #expect(GridLayout.defaultFrame(existing: holeRight, columns: 12) == frame(6, 2, 6, 4))
        #expect(GridLayout.defaultFrame(existing: [], columns: 4) == frame(0, 0, 4, 4))
        #expect(GridLayout.defaultFrame(existing: [], columns: 12, width: 1, height: 1) == frame(0, 0, 2, 2))
        #expect(GridLayout.defaultFrame(existing: [gridPanel(1, 0, 0, 2, 3)], columns: 1) == frame(0, 3, 2, 4))
        #expect(GridLayout.minimumWidth == 2 && GridLayout.minimumHeight == 2)
        #expect(GridLayout.defaultWidth == 6 && GridLayout.defaultHeight == 4)
        #expect(GridLayout.Config.defaultColumns == 12)
    }

    @Test("Appending a group keeps its arrangement below the existing panels, then floats up")
    func appending() {
        let existing = [gridPanel(1, 0, 0, 6, 4)]
        let group = [gridPanel(2, 0, 0, 4, 4), gridPanel(3, 4, 0, 8, 4), gridPanel(4, 0, 4, 12, 6)]
        let result = GridLayout.appending(group, to: existing, columns: 12)
        #expect(result.map(\.id) == [panelID(1), panelID(2), panelID(3), panelID(4)])
        #expect(result.frames == [frame(0, 0, 6, 4), frame(0, 4, 4, 4), frame(4, 4, 8, 4), frame(0, 8, 12, 6)])
        #expect(GridLayout.isValid(result, columns: 12))
        #expect(GridLayout.appending(group, to: [], columns: 12).frames == group.frames)
    }
}
