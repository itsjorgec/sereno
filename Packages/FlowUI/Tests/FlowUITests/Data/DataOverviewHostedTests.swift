// DataOverviewHostedTests — the Data overview on `SectionGrid` (D-106), hosted offscreen as in `SectionGridHarness`:
// it draws its rows (built-in among user tables), a selection redraws the rows whose selection changed, a sort
// reorders without redrawing a row, and a stats refresh that changes one table's row count redraws that row only.
// `SectionTableHost` is shared with the Dashboards list's hosted tests.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Hosts a section view offscreen and counts the `SectionGrid` row bodies an action evaluates.
    @MainActor
    final class SectionTableHost {
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: some View, size: CGSize = CGSize(width: 1100, height: 500)) {
            host = NSHostingView(rootView: AnyView(view))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
        }

        /// Suspends rather than spinning the run loop (as `SectionGridHarness.settle`).
        func settle() async {
            for _ in 0 ..< 4 {
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
        }

        func count(_ action: () async throws -> Void) async rethrows -> Int {
            await settle()
            SectionGridProbe.reset()
            try await action()
            await settle()
            return SectionGridProbe.rows
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }

    /// Part of the serialized section-grid suite: every hosted suite counts bodies through the one global probe.
    extension SectionGridInvalidationTests {
        private func overviewModel() async throws -> (DataModel, UserTables) {
            let database = try AppDatabase.inMemory()
            try await DataPreview.seed(database.userTables)
            let defaults = try #require(UserDefaults(suiteName: "data-overview-hosted-\(UUID().uuidString)"))
            // A fixed clock: the relative times must not move between two measurements.
            let now = Date()
            let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults, now: { now })
            await model.start()
            model.deviceLogStats = DeviceLogStats(rows: 10, bytes: 4096, oldest: now, newest: now)
            return (model, database.userTables)
        }

        @Test("Data overview: built-in and user rows draw; a selection redraws the rows it changes")
        func overviewRowsAndSelection() async throws {
            let (model, _) = try await overviewModel()
            #expect(model.overviewRows.count == 3 && model.overviewRows.contains { $0.isBuiltIn })
            SectionGridProbe.reset()
            let hosted = SectionTableHost(DataOverviewView(model: model))
            defer { hosted.close() }
            await hosted.settle()
            #expect(SectionGridProbe.rows >= 3, "three tables drew: \(SectionGridProbe.rows)")
            let selected = await hosted.count { model.overviewSelection = "readings" }
            #expect(selected == 1, "\(selected)")
            let moved = await hosted.count { model.overviewSelection = "door_events" }
            #expect(moved >= 1 && moved <= 2, "\(moved)")
        }

        @Test("Data overview: a sort from the header binding reorders without redrawing a row")
        func overviewSort() async throws {
            let (model, _) = try await overviewModel()
            let hosted = SectionTableHost(DataOverviewView(model: model))
            defer { hosted.close() }
            let redrawn = await hosted.count {
                model.overviewSort = RowSort(column: OverviewColumn.rows.rawValue, ascending: false)
            }
            #expect(redrawn == 0, "\(redrawn)")
            #expect(model.overviewRows.map(\.id) == ["readings", "door_events", BuiltInTable.deviceEvents])
        }

        @Test("Data overview: a stats refresh that changes one table's row count redraws that row only")
        func overviewStatsRefresh() async throws {
            let (model, tables) = try await overviewModel()
            let hosted = SectionTableHost(DataOverviewView(model: model))
            defer { hosted.close() }
            let builtIn = await hosted.count {
                model.deviceLogStats = DeviceLogStats(rows: 11, bytes: 4096, oldest: nil, newest: nil)
            }
            #expect(builtIn == 1, "the built-in row: \(builtIn)")
            let user = try await hosted.count {
                try await tables.insert(["door": .string("back")], into: "door_events")
                await model.reloadOverview()
            }
            #expect(user == 1, "the door_events row: \(user)")
            let unchanged = await hosted.count { await model.reloadOverview() }
            #expect(unchanged == 0, "a reload that changed nothing: \(unchanged)")
        }

        @Test("Data overview: no tables, the empty state, no rows")
        func overviewEmpty() async throws {
            let database = try AppDatabase.inMemory()
            let defaults = try #require(UserDefaults(suiteName: "data-overview-empty-\(UUID().uuidString)"))
            let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
            await model.start()
            model.deviceLogStats = nil
            SectionGridProbe.reset()
            let hosted = SectionTableHost(DataOverviewView(model: model))
            defer { hosted.close() }
            await hosted.settle()
            #expect(model.overviewRows.isEmpty)
            #expect(SectionGridProbe.rows == 0)
            #expect(SectionGridProbe.grids > 0, "the grid (header and overlay) drew")
        }
    }
#endif
