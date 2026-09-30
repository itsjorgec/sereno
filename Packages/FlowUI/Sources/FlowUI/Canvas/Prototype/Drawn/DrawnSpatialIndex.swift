// DrawnSpatialIndex — the shared `CanvasSpatialIndex` (PRD §11.11) made movable for the drawn renderer
// (ADR 0015 option B): the index built at some point plus the ids moved since, checked linearly.

#if canImport(UIKit)
    import CoreGraphics

    /// A grid index over rectangles that move. Moving an item costs O(1); once more than `rebuildThreshold`
    /// items have moved the grid is rebuilt from the current rects (≈0.2 ms for 800 items).
    struct DrawnSpatialIndex {
        static let rebuildThreshold = 48

        private var base: CanvasSpatialIndex
        private(set) var rects: [CGRect]
        private var moved: Set<Int> = []

        /// `base` must index `rects` with ids equal to array positions (as `CanvasScene` builds them).
        init(base: CanvasSpatialIndex, rects: [CGRect]) {
            self.base = base
            self.rects = rects
        }

        mutating func update(_ id: Int, rect: CGRect) {
            rects[id] = rect
            moved.insert(id)
            if moved.count > Self.rebuildThreshold {
                base = CanvasSpatialIndex(items: rects.enumerated().map { .init(id: $0, rect: $1) })
                moved.removeAll()
            }
        }

        /// Ids whose current rect intersects `rect`, ascending (= paint order).
        func ids(intersecting rect: CGRect) -> [Int] {
            var result = base.ids(intersecting: rect)
            if !moved.isEmpty {
                result.removeAll { moved.contains($0) }
                result.append(contentsOf: moved.filter { rects[$0].intersects(rect) })
            }
            result.sort()
            return result
        }

        /// Ids whose current rect contains `point`, topmost (highest id) first.
        func ids(containing point: CGPoint) -> [Int] {
            var result = base.ids(containing: point)
            if !moved.isEmpty {
                result.removeAll { moved.contains($0) }
                result.append(contentsOf: moved.filter { rects[$0].contains(point) })
            }
            result.sort(by: >)
            return result
        }
    }
#endif
