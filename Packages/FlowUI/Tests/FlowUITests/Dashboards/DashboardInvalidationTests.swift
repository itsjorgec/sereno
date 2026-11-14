// DashboardInvalidationTests — how much of a hosted eight-panel dashboard (`DashboardPerfFixture.panels`: two stats,
// two bars, three 1,000-point line charts, a 1,000-row table) a footer tick, a hover move, one panel's refresh, a
// time-range change and typing in the editor's SQL field evaluate, counted in view bodies (`DashboardProbe`, DEBUG).
// Task dash-perf (2026-11-14). Bounds are counts with headroom where layout may vary, never times; the times are
// printed with `DASH_PERF_PRINT=1`.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    import FlowFormat
    import FlowServices
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// An open eight-panel dashboard hosted offscreen.
    @MainActor
    final class DashboardHarness {
        typealias Fixture = DashboardPerfFixture

        let model: DashboardModel
        let tracker = InFlightTracker()
        let hosted: SectionTableHost
        let panels: [Panel]

        init(
            delay: Duration = .milliseconds(50), panels: [Panel] = Fixture.panels(),
            signals: AsyncStream<DashboardRefreshSignal>? = nil
        ) async throws {
            self.panels = panels
            let runner = PanelRunner(
                query: Fixture.query(delay: delay, tracker: tracker), signals: signals,
                coalesceWindow: .milliseconds(10)
            )
            model = DashboardModel(
                store: InMemoryDashboardStore(dashboards: [
                    Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: panels),
                ]),
                runner: runner,
                autosaveDelay: nil
            )
            hosted = SectionTableHost(DashboardGridHost(model: model), size: CGSize(width: 1400, height: 1100))
            await model.activate(slug: Dashboard.homeSlug)
            try await waitForAllLoaded()
            await settle()
        }

        var runner: PanelRunner {
            model.runner
        }

        func panel(_ title: String) -> Panel {
            panels.first { $0.title == title } ?? panels[0]
        }

        var allLoaded: Bool {
            panels.allSatisfy { panel in
                if case .loaded = runner.state(for: panel.id) {
                    !runner.isRunning(panel.id)
                } else {
                    false
                }
            }
        }

        func waitForAllLoaded() async throws {
            try await UITest.waitUntil("all panels loaded") { allLoaded }
        }

        func settle() async {
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { DashboardProbe.total }
        }

        func close() {
            model.deactivate()
            hosted.close()
        }
    }

    extension SectionGridInvalidationTests {
        private typealias Fixture = DashboardPerfFixture

        private static func counts() -> String {
            DashboardProbe.Counter.allCases.map { "\($0)=\(DashboardProbe[$0])" }.joined(separator: " ")
                + " makes=\(DashboardProbe.madeCount) onMain=\(DashboardProbe.madeOnMainCount)"
        }

        @Test("Dashboard at rest, eight log line charts: no chart is rebuilt by ticks or by unchanged refreshes")
        func idleDashboard() async throws {
            let (signals, continuation) = AsyncStream.makeStream(of: DashboardRefreshSignal.self)
            let harness = try await DashboardHarness(
                delay: .milliseconds(5), panels: Fixture.logLinePanels(), signals: signals
            )
            defer {
                continuation.finish()
                harness.close()
            }
            // At rest: the footers tick, nothing else runs.
            DashboardProbe.reset()
            let until = ContinuousClock.now + .milliseconds(2200)
            while ContinuousClock.now < until {
                try await Task.sleep(for: .milliseconds(50))
                harness.hosted.host.layoutSubtreeIfNeeded()
                harness.hosted.window.displayIfNeeded()
            }
            Fixture.report("at rest 2.2 s, 8 log line charts: " + Self.counts())
            #expect(DashboardProbe[.lineCharts] == 0)
            #expect(DashboardProbe[.cards] == 0)
            // Device-log flushes (the owner's Home writes the log all the time): three coalesced refreshes of all
            // eight panels whose data did not change.
            DashboardProbe.reset()
            for _ in 0 ..< 3 {
                continuation.yield(.deviceLog(DeviceLogFlush(rows: 1, at: .now)))
                try await Task.sleep(for: .milliseconds(40))
                try await harness.waitForAllLoaded()
                await harness.settle()
            }
            Fixture.report("3 device-log refreshes, unchanged data, 8 log line charts: " + Self.counts())
            #expect(DashboardProbe.madeCount == 24)
            // Before: 24 (every refreshed chart rebuilt its marks); a stray layout pass may still draw one.
            #expect(DashboardProbe[.lineCharts] <= 2)
            // Each refreshed card redraws as its run starts and as it lands.
            #expect(DashboardProbe[.cards] <= 3 * 8 * 3)
        }

        @Test("Dashboard: refreshing every panel with unchanged results rebuilds no chart and re-sorts no table")
        func refreshAllUnchanged() async throws {
            let harness = try await DashboardHarness(delay: .milliseconds(5))
            defer { harness.close() }
            DashboardProbe.reset()
            for _ in 0 ..< 2 {
                harness.runner.refreshAll()
                try await harness.waitForAllLoaded()
                await harness.settle()
            }
            Fixture.report("2 refreshes of all 8 panels, unchanged results: " + Self.counts())
            #expect(DashboardProbe.madeCount == 16)
            // Before: every refresh rebuilt each line and bar chart and re-sorted the table (3 + 2 + 1 a refresh).
            #expect(DashboardProbe[.lineCharts] <= 1)
            #expect(DashboardProbe[.barCharts] == 0)
            #expect(DashboardProbe[.tableOrders] == 0)
        }

        @Test("Dashboard: the footer's age tick re-evaluates only the footer text, never a card or a chart")
        func footerTick() async throws {
            let harness = try await DashboardHarness()
            defer { harness.close() }
            DashboardProbe.reset()
            let until = ContinuousClock.now + .milliseconds(2500)
            while ContinuousClock.now < until {
                try await Task.sleep(for: .milliseconds(50))
                harness.hosted.host.layoutSubtreeIfNeeded()
                harness.hosted.window.displayIfNeeded()
            }
            Fixture.report("footer tick 2.5 s, 8 cards: " + Self.counts())
            #expect(DashboardProbe[.cards] == 0)
            #expect(DashboardProbe[.lineCharts] == 0)
            #expect(DashboardProbe[.barCharts] == 0)
            #expect(DashboardProbe[.tables] == 0)
        }

        @Test("Dashboard: one panel's refresh re-evaluates that card only; no sibling chart or table is rebuilt")
        func onePanelRefresh() async throws {
            let harness = try await DashboardHarness()
            defer { harness.close() }
            DashboardProbe.reset()
            let line = harness.panel("line-1")
            harness.runner.refresh(line.id)
            try await UITest.waitUntil("refreshed") { !harness.runner.isRunning(line.id) }
            await harness.settle()
            Fixture.report("one panel refresh (line-1), 8 cards: " + Self.counts())
            // Its run starts (progress mark) and its result lands: two bodies of that card; before: 16 (every card
            // twice).
            #expect(DashboardProbe[.cards] <= 3)
            #expect(DashboardProbe[.lineCharts] <= 2)
            #expect(DashboardProbe[.barCharts] == 0)
            #expect(DashboardProbe[.tables] == 0)
        }

        @Test("Dashboard: a time-range change runs the eight queries at once and shapes each result off the main actor")
        func timeRangeFanOut() async throws {
            let harness = try await DashboardHarness()
            defer { harness.close() }
            await harness.tracker.reset()
            DashboardProbe.reset()
            let started = ContinuousClock.now
            harness.model.setTimeRange(.preset(.last7Days))
            try await harness.waitForAllLoaded()
            let loaded = ContinuousClock.now - started
            await harness.settle()
            let maxInFlight = await harness.tracker.maxInFlight
            Fixture.report(String(
                format: "time range change, 8 panels, 50 ms queries: all loaded after %.0f ms, %d in flight at once; ",
                Fixture.milliseconds(loaded), maxInFlight
            ) + Self.counts())
            #expect(maxInFlight == 8)
            #expect(DashboardProbe.madeCount == 8)
            // Shaped inside each run, off the main actor (before: all 8 on the main actor).
            #expect(DashboardProbe.madeOnMainCount == 0)
            // Each card: one redraw as its run starts (the progress mark) and one as its result lands, with headroom.
            #expect(DashboardProbe[.cards] <= 8 * 3)
            #expect(DashboardProbe[.lineCharts] <= 3 * 2)
        }

        @Test("Line chart: 100 hover moves never rebuild the marks; only the hover layer follows the pointer")
        func lineHover() async {
            let data = PanelData.make(Fixture.lineResult(buckets: 360), options: Fixture.lineOptions)
            guard case let .line(line) = data.content else {
                Issue.record("not a line")
                return
            }
            let hover = LineHoverModel()
            DashboardProbe.reset()
            let hosted = SectionTableHost(
                LineChartPanel(line: line, hover: hover), size: CGSize(width: 900, height: 320)
            )
            defer { hosted.close() }
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { DashboardProbe.total }
            DashboardProbe.reset()
            let started = ContinuousClock.now
            for move in 0 ..< 100 {
                hover.entry = move * 3
                hover.side = move < 50 ? .trailing : .leading
                hosted.host.layoutSubtreeIfNeeded()
                hosted.window.displayIfNeeded()
                await Task.yield()
            }
            let elapsed = ContinuousClock.now - started
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { DashboardProbe.total }
            Fixture.report(String(
                format: "hover, 1800-point line, 100 moves: %.1f ms (%.2f ms a move); ",
                Fixture.milliseconds(elapsed), Fixture.milliseconds(elapsed) / 100
            ) + Self.counts())
            #expect(DashboardProbe[.lineCharts] == 0)
            #expect(DashboardProbe[.lineHovers] >= 50)
        }

        @Test("Line chart: first draw time for 500, 1,000, 1,800 and 4,000 points")
        func lineDrawCost() {
            for (buckets, rooms) in [(100, 5), (200, 5), (360, 5), (500, 10)] {
                let result = Fixture.lineResult(buckets: buckets, roomCount: rooms)
                guard case let .line(line) = PanelData.make(result, options: Fixture.lineOptions).content else {
                    continue
                }
                let points = line.series.reduce(0) { $0 + $1.points.count }
                var best = Double.infinity
                for _ in 0 ..< 3 {
                    let started = ContinuousClock.now
                    let hosted = SectionTableHost(LineChartPanel(line: line), size: CGSize(width: 900, height: 320))
                    hosted.host.layoutSubtreeIfNeeded()
                    hosted.window.displayIfNeeded()
                    best = min(best, Fixture.milliseconds(ContinuousClock.now - started))
                    hosted.close()
                }
                Fixture.report(String(format: "line chart first draw, %d points: %.1f ms", points, best))
            }
        }

        @Test("Panel editor: typing in the SQL field never re-shapes the preview's result")
        func previewTyping() async {
            let result = Fixture.lineResult(buckets: 200)
            let panel = Panel(
                title: "T", frame: GridFrame(x: 0, y: 0, width: 6, height: 4), options: Fixture.lineOptions,
                sql: "SELECT 1"
            )
            let model = PanelEditorModel(panel: panel, columns: 12) { _ in result }
            await model.runPreview()
            let hosted = SectionTableHost(PanelPreviewPane(model: model), size: CGSize(width: 900, height: 400))
            defer { hosted.close() }
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { DashboardProbe.total }
            DashboardProbe.reset()
            let started = ContinuousClock.now
            for key in 0 ..< 20 {
                model.sql += key.isMultiple(of: 5) ? "\n" : "x"
                hosted.host.layoutSubtreeIfNeeded()
                hosted.window.displayIfNeeded()
                await Task.yield()
            }
            let elapsed = ContinuousClock.now - started
            await HostedSettle.wait(host: hosted.host, window: hosted.window) { DashboardProbe.total }
            Fixture.report(String(format: "preview, 20 keystrokes: %.1f ms; ", Fixture.milliseconds(elapsed))
                + Self.counts())
            // Before: 20 shapes and 20 chart rebuilds (about 23 ms a key).
            #expect(DashboardProbe.madeCount == 0)
            // The chart (Equatable on its line) is not rebuilt per key; one late layout pass may draw it once.
            #expect(DashboardProbe[.lineCharts] <= 1)
        }
    }
#endif
