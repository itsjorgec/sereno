// ChartBucketerTests — exact bucket averages and x ordering (ADR 0031 §3).

@testable import FlowUI
import Testing

@Suite("Chart bucketer")
struct ChartBucketerTests {
    private typealias Point = ChartBucketer.Point

    @Test("the cap is 500 points")
    func cap() {
        #expect(ChartBucketer.maxPoints == 500)
    }

    @Test("a series at or under the cap comes back sorted by x, unchanged otherwise")
    func underCap() {
        let points = [Point(x: 3, y: 30), Point(x: 1, y: 10), Point(x: 2, y: 20)]
        #expect(ChartBucketer.bucket(points, maxPoints: 3) == [
            Point(x: 1, y: 10), Point(x: 2, y: 20), Point(x: 3, y: 30),
        ])
        #expect(ChartBucketer.bucket([]) == [])
    }

    @Test("equal x keep their input order")
    func stableOrder() {
        let points = [Point(x: 1, y: 2), Point(x: 0, y: 9), Point(x: 1, y: 1)]
        #expect(ChartBucketer.bucket(points) == [Point(x: 0, y: 9), Point(x: 1, y: 2), Point(x: 1, y: 1)])
    }

    @Test("six points into three buckets average pairs of x and y")
    func exactPairs() {
        let points = (0 ..< 6).reversed().map { Point(x: Double($0), y: Double($0 * 10)) }
        #expect(ChartBucketer.bucket(points, maxPoints: 3) == [
            Point(x: 0.5, y: 5), Point(x: 2.5, y: 25), Point(x: 4.5, y: 45),
        ])
    }

    @Test("uneven buckets follow i·n/m: seven points into three are 2, 2 and 3")
    func unevenBuckets() {
        let points = (1 ... 7).map { Point(x: Double($0), y: Double($0)) }
        #expect(ChartBucketer.bucket(points, maxPoints: 3) == [
            Point(x: 1.5, y: 1.5), Point(x: 3.5, y: 3.5), Point(x: 6, y: 6),
        ])
    }

    @Test("1 000 points become exactly 500, each the mean of two neighbours, in x order")
    func defaultCap() {
        let points = (0 ..< 1000).map { Point(x: Double(999 - $0), y: Double(999 - $0) * 2) }
        let bucketed = ChartBucketer.bucket(points)
        #expect(bucketed.count == 500)
        #expect(bucketed.first == Point(x: 0.5, y: 1))
        #expect(bucketed.last == Point(x: 998.5, y: 1997))
        #expect(zip(bucketed, bucketed.dropFirst()).allSatisfy { $0.x < $1.x })
    }

    @Test("a cap below one is treated as one")
    func tinyCap() {
        let points = [Point(x: 1, y: 1), Point(x: 3, y: 5)]
        #expect(ChartBucketer.bucket(points, maxPoints: 0) == [Point(x: 2, y: 3)])
    }
}
