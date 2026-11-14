// DashboardProbe — counts how often the dashboard's card, chart, footer and table views are built and how often
// `PanelData.make` shapes a result, for the count-based regression tests in `DashboardInvalidationTests` (task
// dash-perf, 2026-11-14). Debug builds only; a release build compiles every call to nothing.

#if DEBUG
    import Foundation
    import Synchronization

    @MainActor
    enum DashboardProbe {
        enum Counter: Hashable, CaseIterable {
            /// `PanelCardView` bodies.
            case cards
            /// `PanelBody` bodies.
            case panelBodies
            /// Line charts built with their marks.
            case lineCharts
            /// Line hover layers evaluated (guide, dots, callout).
            case lineHovers
            /// Bar charts built with their marks.
            case barCharts
            /// `PanelFooter` bodies.
            case footers
            /// Footer text evaluations inside its `TimelineView` (one per tick per card).
            case footerTicks
            /// `TablePanel` bodies.
            case tables
            /// Row orders computed by table panels (`TableOrderCache` misses).
            case tableOrders
            /// `PanelPreviewPane` bodies.
            case previews
        }

        static var counts: [Counter: Int] = [:]

        /// `PanelData.make` calls, from any isolation.
        nonisolated static let makes = Atomic<Int>(0)
        /// The `PanelData.make` calls made on the main thread.
        nonisolated static let makesOnMain = Atomic<Int>(0)

        static func reset() {
            counts = [:]
            makes.store(0, ordering: .relaxed)
            makesOnMain.store(0, ordering: .relaxed)
        }

        static subscript(_ counter: Counter) -> Int {
            counts[counter] ?? 0
        }

        /// Every view counter, summed: `HostedSettle`'s signal while a dashboard view settles.
        static var total: Int {
            counts.values.reduce(0, +)
        }

        static func hit(_ counter: Counter) -> Bool {
            counts[counter, default: 0] += 1
            return true
        }

        nonisolated static func made() {
            makes.add(1, ordering: .relaxed)
            if Thread.isMainThread {
                makesOnMain.add(1, ordering: .relaxed)
            }
        }

        nonisolated static var madeOnMainCount: Int {
            makesOnMain.load(ordering: .relaxed)
        }

        nonisolated static var madeCount: Int {
            makes.load(ordering: .relaxed)
        }
    }
#endif
