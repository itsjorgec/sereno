// HoverIndex — what a chart's pointer finds (D-120), built once per result inside `PanelData` so a pointer move is
// a lookup, never a re-shape: every x any line series has, ordered, with each series' value there (a binary search
// finds the nearest), and bars grouped by category. Pure and UIKit-free; tested by swift test.

import Foundation

/// Every distinct x of a line chart's (bucketed) series, with each series' value at that x.
public struct LineHoverIndex: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        public var x: PanelData.XValue
        /// One slot per series, in series order; `nil` where that series has no point at this x.
        public var values: [Double?]
    }

    /// Ordered by x for dates and numbers; in first-seen order for text (the chart's category order).
    public private(set) var entries: [Entry] = []
    /// `entries`' x as numbers, ascending (empty for text x).
    private var positions: [Double] = []
    private var lookup: [PanelData.XValue: Int] = [:]

    public init(series: [PanelData.Line.Series]) {
        for (slot, line) in series.enumerated() {
            for point in line.points {
                let index: Int
                if let known = lookup[point.x] {
                    index = known
                } else {
                    index = entries.count
                    lookup[point.x] = index
                    entries.append(Entry(x: point.x, values: Array(repeating: nil, count: series.count)))
                }
                entries[index].values[slot] = point.value
            }
        }
        let numeric = entries.compactMap { Self.position(of: $0.x) }
        guard numeric.count == entries.count, !entries.isEmpty else { return }
        entries.sort { (Self.position(of: $0.x) ?? 0) < (Self.position(of: $1.x) ?? 0) }
        positions = entries.compactMap { Self.position(of: $0.x) }
        lookup = Dictionary(uniqueKeysWithValues: entries.enumerated().map { ($1.x, $0) })
    }

    /// The x as a number on the axis: seconds since 1970 for a date, the number itself; `nil` for text.
    public static func position(of x: PanelData.XValue) -> Double? {
        switch x {
        case let .date(date): date.timeIntervalSince1970
        case let .number(number): number
        case .text: nil
        }
    }

    /// The entry whose x is nearest `position` (dates and numbers; a tie goes left); `nil` when there is none.
    public func nearest(to position: Double) -> Int? {
        guard !positions.isEmpty else { return nil }
        var low = 0
        var high = positions.count
        while low < high {
            let mid = (low + high) / 2
            if positions[mid] < position {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low == 0 {
            return 0
        }
        if low == positions.count {
            return positions.count - 1
        }
        return position - positions[low - 1] <= positions[low] - position ? low - 1 : low
    }

    /// The entry at exactly `x` (a text category under the pointer); `nil` when no series has it.
    public func entry(at x: PanelData.XValue) -> Int? {
        lookup[x]
    }
}

/// A bar chart's bars by category, in point order.
public struct BarHoverIndex: Sendable, Hashable {
    private var byCategory: [String: [Int]] = [:]

    public init(points: [PanelData.Bar.Point]) {
        for (offset, point) in points.enumerated() {
            byCategory[point.category, default: []].append(offset)
        }
    }

    /// Offsets into `points` of the bars in `category`.
    public func points(in category: String) -> [Int] {
        byCategory[category] ?? []
    }
}
