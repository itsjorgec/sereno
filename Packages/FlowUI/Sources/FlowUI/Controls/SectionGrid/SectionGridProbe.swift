// SectionGridProbe — counts how often `SectionGrid`'s own body, its header cells and its rows are evaluated, for the
// count-based tests in `SectionGridInvalidationTests` (the same idea as `DataGridProbe`). Debug builds only.

#if DEBUG
    @MainActor
    enum SectionGridProbe {
        /// `SectionGrid` bodies evaluated since the last ``reset()``.
        static var grids = 0
        /// Header cell bodies evaluated since the last ``reset()``.
        static var headerCells = 0
        /// Row bodies (rows and the group header) evaluated since the last ``reset()``.
        static var rows = 0

        static func reset() {
            grids = 0
            headerCells = 0
            rows = 0
        }

        static func grid() -> Bool {
            grids += 1
            return true
        }

        static func headerCell() -> Bool {
            headerCells += 1
            return true
        }

        static func row() -> Bool {
            rows += 1
            return true
        }
    }
#endif
