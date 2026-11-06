// DataGridProbe — counts how often the Data grid's row and cell views are built, for the count-based regression tests
// in `DataGridInvalidationTests` (2026-11-06: a 500-row page re-evaluated every row on each hover or scroll tick).
// Debug builds only; a release build compiles every call to nothing.

#if DEBUG
    @MainActor
    enum DataGridProbe {
        /// Row view bodies evaluated since the last ``reset()``.
        static var rows = 0
        /// Cell view bodies evaluated since the last ``reset()``.
        static var cells = 0
        /// Header row bodies evaluated since the last ``reset()``.
        static var headers = 0
        /// `DataGrid` bodies evaluated since the last ``reset()``.
        static var grids = 0
        /// Frozen-cell slots (`DataGridFrozenSlot`) evaluated since the last ``reset()``.
        static var frozen = 0

        static func reset() {
            rows = 0
            cells = 0
            headers = 0
            grids = 0
            frozen = 0
        }

        static func frozenSlot() -> Bool {
            frozen += 1
            return true
        }

        static func grid() -> Bool {
            grids += 1
            return true
        }

        static func row() -> Bool {
            rows += 1
            return true
        }

        static func cell() -> Bool {
            cells += 1
            return true
        }

        static func header() -> Bool {
            headers += 1
            return true
        }
    }
#endif
