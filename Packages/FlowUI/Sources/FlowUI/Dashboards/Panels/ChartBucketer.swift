// ChartBucketer — caps a chart series at `maxPoints` by averaging it into buckets by x (ADR 0031 §3, wave 1).
// Pure and UIKit-free; wave 2 adds SQL-side grouping through `:bucket_seconds`.

import Foundation

public enum ChartBucketer {
    /// The most points one series draws.
    public static let maxPoints = 500

    public struct Point: Sendable, Hashable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    /// `points` ordered by x (stable, so equal x keep their order). When there are more than `maxPoints`, the
    /// ordered points are cut into `maxPoints` contiguous buckets of near-equal size (bucket `i` holds the indices
    /// `i·n/m ..< (i+1)·n/m`) and each bucket becomes one point at the mean of its x and the mean of its y.
    public static func bucket(_ points: [Point], maxPoints: Int = ChartBucketer.maxPoints) -> [Point] {
        let sorted = points.enumerated()
            .sorted { $0.element.x == $1.element.x ? $0.offset < $1.offset : $0.element.x < $1.element.x }
            .map(\.element)
        let limit = max(1, maxPoints)
        guard sorted.count > limit else { return sorted }
        let count = sorted.count
        return (0 ..< limit).map { index in
            let lower = index * count / limit
            let upper = (index + 1) * count / limit
            let slice = sorted[lower ..< upper]
            let size = Double(slice.count)
            return Point(
                x: slice.reduce(0) { $0 + $1.x } / size,
                y: slice.reduce(0) { $0 + $1.y } / size
            )
        }
    }
}
