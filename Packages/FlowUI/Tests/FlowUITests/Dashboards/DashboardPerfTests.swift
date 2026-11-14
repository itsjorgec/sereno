// DashboardPerfTests — the pure measurements of task dash-perf (2026-11-14): how long `PanelData.make` takes over a
// 1,000-row result (the work a result costs before it reaches a card), how many points reach Swift Charts for the
// humidity "over time" sample at each range, and what the table panel's sort costs over 1,000 rows. Bounds are loose
// (CI machines); `DASH_PERF_PRINT=1` prints the numbers.

import FlowEngine
import FlowFormat
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard performance (pure)")
struct DashboardPerfTests {
    typealias Fixture = DashboardPerfFixture

    @Test("shaping a 1,000-row line result, a bar and a 1,000-row table")
    func shapingCost() {
        let line = Fixture.lineResult(buckets: 200)
        let lineMS = Fixture.best { _ = PanelData.make(line, options: Fixture.lineOptions) }
        let bar = Fixture.barResult()
        let barMS = Fixture.best { _ = PanelData.make(bar, options: .bar(BarOptions(x: "room", y: "humidity"))) }
        let table = Fixture.tableResult()
        let tableMS = Fixture.best { _ = PanelData.make(table, options: .table) }
        Fixture.report(String(
            format: "make line 1000 rows %.2f ms, bar %.3f ms, table 1000 rows %.3f ms",
            lineMS,
            barMS,
            tableMS
        ))
        #expect(lineMS < 250)
    }

    @Test("points reaching Swift Charts for the humidity over-time sample at 24 h, 7 d, 30 d and 90 d, 5 rooms")
    func chartPointCounts() {
        for preset in [DashboardTimeRange.Preset.last24Hours, .last7Days, .last30Days, .last90Days] {
            let bucket = TimeBucket.seconds(forSpan: preset.seconds)
            let buckets = Int(preset.seconds) / bucket
            let rows = buckets * 5
            // The query cap: a panel gets at most `defaultQueryLimit` rows (ADR 0031 §3).
            let capped = min(rows, UserTables.defaultQueryLimit)
            let result = Fixture.lineResult(buckets: capped / 5, bucketSeconds: bucket)
            let data = PanelData.make(result, options: Fixture.lineOptions)
            guard case let .line(line) = data.content else {
                Issue.record("not a line")
                return
            }
            let points = line.series.reduce(0) { $0 + $1.points.count }
            Fixture.report(
                "\(preset.title): bucket \(bucket) s, \(buckets) buckets × 5 = \(rows) rows; "
                    + "\(capped) after the row cap\(rows > capped ? " (TRUNCATED)" : ""); \(points) points drawn"
            )
            #expect(points <= UserTables.defaultQueryLimit)
        }
        // Per series or in total: 10 series of 1,000 points each.
        let wide = Fixture.lineResult(buckets: 1000, roomCount: 8)
        if case let .line(line) = PanelData.make(wide, options: Fixture.lineOptions).content {
            let points = line.series.reduce(0) { $0 + $1.points.count }
            Fixture
                .report("8 series × 1000 points in: \(points) points drawn (cap \(ChartBucketer.maxPoints) per series)")
        }
    }

    @Test("the table panel's sort over 1,000 rows")
    func tableSortCost() {
        let table = Fixture.tableResult()
        let columns = table.columns.map(\.name)
        let none = Fixture.best { _ = DataGridResultSort.order(table.rows, columns: columns, by: nil) }
        let number = Fixture.best {
            _ = DataGridResultSort.order(
                table.rows,
                columns: columns,
                by: ResultSort(column: "value", ascending: false)
            )
        }
        let text = Fixture.best {
            _ = DataGridResultSort.order(table.rows, columns: columns, by: ResultSort(column: "room", ascending: true))
        }
        Fixture.report(String(
            format: "table sort 1000 rows: none %.3f ms, number %.2f ms, text %.2f ms",
            none,
            number,
            text
        ))
        #expect(number < 250)
    }
}

#if DEBUG
    @Suite("Table panel order cache")
    @MainActor
    struct TableOrderCacheTests {
        private func table() -> PanelData.Table {
            let result = DashboardPerfFixture.tableResult()
            return PanelData.Table(columns: result.columns, rows: result.rows)
        }

        @Test("the order is computed once per rows and sort, however often the body asks")
        func cachesOrder() {
            DashboardProbe.reset()
            let cache = TableOrderCache()
            let table = table()
            let sort = ResultSort(column: "room", ascending: true)
            let first = cache.order(table, by: sort)
            for _ in 0 ..< 10 {
                #expect(cache.order(table, by: sort) == first)
            }
            #expect(DashboardProbe[.tableOrders] == 1)
            #expect(first == DataGridResultSort.order(table.rows, columns: table.columns.map(\.name), by: sort))
            _ = cache.order(table, by: ResultSort(column: "room", ascending: false))
            var changed = table
            changed.rows.removeLast()
            #expect(cache.order(changed, by: nil) == Array(changed.rows.indices))
            #expect(DashboardProbe[.tableOrders] == 3)
        }
    }
#endif
