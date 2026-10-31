// GridLayout — pure grid math for dashboard panels (ADR 0031 §1, §5; D-64).

/// Pure functions over a dashboard's panels: clamp, place with push-down, resize, float up, keyboard
/// steps and the default frame of a new panel (ADR 0031 §5, D-64).
///
/// Every function returns the panels in the order it was given (declaration order is the document's,
/// not the grid's) and changes only frames. Results are deterministic: ties are broken by `y`, then
/// `x`, then array position. Every layout a function returns has been floated up, so panels never
/// overlap and leave no gap a panel could rise into.
public enum GridLayout {
    /// The grid configuration stored in a dashboard (`{ "columns": 12 }`).
    public struct Config: Sendable, Hashable, Codable {
        /// The number of columns (ADR 0031 §1, D-64).
        public var columns: Int

        /// The wave-1 grid width.
        public static let defaultColumns = 12

        /// Creates a configuration.
        public init(columns: Int = Config.defaultColumns) {
            self.columns = columns
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            columns = try container.decodeIfPresent(Int.self, forKey: .columns) ?? Config.defaultColumns
        }
    }

    /// The smallest panel width in columns (D-64).
    public static let minimumWidth = 2
    /// The smallest panel height in rows (D-64).
    public static let minimumHeight = 2
    /// The width of a new panel (D-64).
    public static let defaultWidth = 6
    /// The height of a new panel (D-64).
    public static let defaultHeight = 4

    // MARK: Checks

    /// Whether `frame` is in bounds and at least the minimum size: `0 ≤ x`, `0 ≤ y`, `x + w ≤ columns`,
    /// `w ≥ 2`, `h ≥ 2` (ADR 0031 §1, D-64).
    public static func isValid(_ frame: GridFrame, columns: Int) -> Bool {
        frame.x >= 0 && frame.y >= 0 && frame.width >= minimumWidth && frame.height >= minimumHeight
            && frame.maxX <= columns
    }

    /// Whether every frame is valid and no two panels overlap.
    public static func isValid(_ panels: [Panel], columns: Int) -> Bool {
        guard panels.allSatisfy({ isValid($0.frame, columns: columns) }) else { return false }
        for (offset, panel) in panels.enumerated() {
            for other in panels[(offset + 1)...] where panel.frame.intersects(other.frame) {
                return false
            }
        }
        return true
    }

    /// The panels other than `id` whose frames share a cell with `frame`, in array order.
    public static func collisions(
        of frame: GridFrame,
        in panels: [Panel],
        excluding id: Panel.ID? = nil
    ) -> [Panel.ID] {
        panels.filter { $0.id != id && $0.frame.intersects(frame) }.map(\.id)
    }

    /// `frame` brought into bounds: at least 2×2, at most `columns` wide, `x` shifted left so the panel
    /// fits, `x` and `y` not negative.
    public static func clamped(_ frame: GridFrame, columns: Int) -> GridFrame {
        let width = max(minimumWidth, min(frame.width, columns))
        let height = max(minimumHeight, frame.height)
        let x = max(0, min(frame.x, columns - width))
        return GridFrame(x: x, y: max(0, frame.y), width: width, height: height)
    }

    // MARK: Layout

    /// Compacts the layout upward: in order of `y`, then `x`, each panel rises until it meets a panel
    /// above it or row 0, and a panel that overlaps one already settled moves down below it. Panels do
    /// not jump over each other and `x` never changes.
    public static func floatUp(_ panels: [Panel]) -> [Panel] {
        let order = panels.indices.sorted { lhs, rhs in
            let left = panels[lhs].frame
            let right = panels[rhs].frame
            return (left.y, left.x, lhs) < (right.y, right.x, rhs)
        }
        var result = panels
        var settled: [GridFrame] = []
        for index in order {
            var frame = result[index].frame
            if settled.contains(where: { $0.intersects(frame) }) {
                while let bottom = settled.filter({ $0.intersects(frame) }).map(\.maxY).max() {
                    frame.y = bottom
                }
            } else {
                // Nothing overlaps, so every settled panel sharing a column is either wholly above
                // (maxY ≤ y) or wholly below; the frame rises to the lowest bottom edge above it.
                let stop = settled
                    .filter { $0.x < frame.maxX && frame.x < $0.maxX && $0.maxY <= frame.y }
                    .map(\.maxY)
                    .max() ?? 0
                frame.y = stop
            }
            settled.append(frame)
            result[index].frame = frame
        }
        return result
    }

    /// Every frame clamped into bounds, then floated up: turns any decoded layout into a valid one.
    public static func normalized(_ panels: [Panel], columns: Int) -> [Panel] {
        floatUp(panels.map { panel in
            var panel = panel
            panel.frame = clamped(panel.frame, columns: columns)
            return panel
        })
    }

    /// Moves panel `id` to `frame` (clamped), then floats the layout up (D-64 drag and drop).
    ///
    /// A panel the new frame covers moves out of the way: up above it when that panel's top is above
    /// the new top and it fits in the rows above, otherwise down below it. The first rule lets a drag
    /// past a neighbour's top swap the two; the second is the push-down. Unknown `id`: unchanged.
    public static func place(_ id: Panel.ID, at frame: GridFrame, in panels: [Panel], columns: Int) -> [Panel] {
        resolve(id, at: clamped(frame, columns: columns), in: panels, allowLift: true)
    }

    /// Resizes panel `id` to `width` × `height` with its top-left corner fixed (D-64 resize handle).
    /// The size is clamped to 2×2 and to the columns right of `x`; panels it now covers are pushed down,
    /// then the layout floats up. Unknown `id`: unchanged.
    public static func resize(
        _ id: Panel.ID,
        width: Int,
        height: Int,
        in panels: [Panel],
        columns: Int
    ) -> [Panel] {
        guard let current = panels.first(where: { $0.id == id })?.frame else { return panels }
        let available = max(minimumWidth, columns - current.x)
        let target = GridFrame(
            x: current.x,
            y: current.y,
            width: max(minimumWidth, min(width, available)),
            height: max(minimumHeight, height)
        )
        return resolve(id, at: clamped(target, columns: columns), in: panels, allowLift: false)
    }

    /// The keyboard move of D-64 (arrows, one cell per press), clamped to the grid.
    ///
    /// Horizontal steps apply directly. Because the layout floats up, a one-row vertical step can be
    /// undone at once (a panel cannot sink into empty space, nor rise past a taller neighbour by one
    /// row), so a vertical step grows until the panel's row actually changes: ↓ then swaps with the
    /// panel below, ↑ with the panel above. When no step changes it (the bottom or top panel), the
    /// result is the layout with only the horizontal part applied.
    public static func move(_ id: Panel.ID, dx: Int, dy: Int, in panels: [Panel], columns: Int) -> [Panel] {
        guard let current = panels.first(where: { $0.id == id })?.frame else { return panels }
        let start = clamped(current, columns: columns)
        var target = start
        target.x += dx
        target.y += dy
        target = clamped(target, columns: columns)
        let first = place(id, at: target, in: panels, columns: columns)
        guard dy != 0 else { return first }
        let limit = panels.map(\.frame.maxY).max() ?? 0
        var row = target.y
        while row >= 0, row <= limit {
            var candidate = target
            candidate.y = row
            let layout = place(id, at: candidate, in: panels, columns: columns)
            if let moved = layout.first(where: { $0.id == id })?.frame,
               dy > 0 ? moved.y > start.y : moved.y < start.y
            {
                return layout
            }
            row += dy > 0 ? 1 : -1
        }
        return first
    }

    /// The keyboard resize of D-64 (⇧-arrows, one cell per press), clamped to 2×2 and the grid.
    public static func resize(_ id: Panel.ID, dw: Int, dh: Int, in panels: [Panel], columns: Int) -> [Panel] {
        guard let current = panels.first(where: { $0.id == id })?.frame else { return panels }
        return resize(id, width: current.width + dw, height: current.height + dh, in: panels, columns: columns)
    }

    /// The frame for a new panel: `width` × `height` (6×4 by default, clamped) at the first free spot,
    /// scanning rows from the top and columns from the left (D-64). Row-major scanning finds the
    /// highest free spot, so the frame is already floated up.
    public static func defaultFrame(
        existing panels: [Panel],
        columns: Int,
        width: Int = defaultWidth,
        height: Int = defaultHeight
    ) -> GridFrame {
        let size = clamped(GridFrame(x: 0, y: 0, width: width, height: height), columns: columns)
        let bottom = panels.map(\.frame.maxY).max() ?? 0
        guard columns >= size.width else { return GridFrame(x: 0, y: bottom, width: size.width, height: size.height) }
        for y in 0 ... bottom {
            for x in 0 ... (columns - size.width) {
                let candidate = GridFrame(x: x, y: y, width: size.width, height: size.height)
                if !panels.contains(where: { $0.frame.intersects(candidate) }) {
                    return candidate
                }
            }
        }
        return GridFrame(x: 0, y: bottom, width: size.width, height: size.height) // unreachable: row `bottom` is free
    }

    /// Adds a group of panels laid out among themselves (such as the humidity samples) below the
    /// existing ones, keeping the group's relative arrangement, then floats the layout up (D-63).
    public static func appending(_ group: [Panel], to panels: [Panel], columns: Int) -> [Panel] {
        let offset = panels.map(\.frame.maxY).max() ?? 0
        let shifted = group.map { panel in
            var panel = panel
            panel.frame.y += offset
            panel.frame = clamped(panel.frame, columns: columns)
            return panel
        }
        return floatUp(panels + shifted)
    }

    // MARK: Private

    /// Sets the frame of `id` to `target` (already clamped), moves the panels it covers out of the way
    /// and floats up.
    private static func resolve(_ id: Panel.ID, at target: GridFrame, in panels: [Panel], allowLift: Bool) -> [Panel] {
        guard let index = panels.firstIndex(where: { $0.id == id }) else { return panels }
        var result = panels
        result[index].frame = target
        for other in result.indices where other != index && result[other].frame.intersects(target) {
            let frame = result[other].frame
            if allowLift, frame.y < target.y, target.y - frame.height >= 0 {
                result[other].frame.y = target.y - frame.height
            } else {
                result[other].frame.y = target.maxY
            }
        }
        return floatUp(result)
    }
}
