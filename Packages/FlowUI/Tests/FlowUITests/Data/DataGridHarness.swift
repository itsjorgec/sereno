// DataGridHarness — hosts the real `DataGrid` over a `DataModel` holding an invented 500-row page shaped like the
// built-in Device events table, in an offscreen `NSHostingView` inside an `NSWindow` that is never shown, so tests
// can count how many grid, row and cell bodies a hover, a scroll, a selection or a reload evaluates (`DataGridProbe`).
// macOS-hosted SwiftUI is not Catalyst, but invalidation is the same engine. No real database: an in-memory store
// gives the model its `tables`, and every page comes from the injected `pageLoader`.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowEngine
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI

    @MainActor
    final class DataGridHarness {
        static let table = "device_events_fixture"

        let model: DataModel
        let hover = DataGridHover()
        let headerHover = DataGridHeaderHover()
        let scrollX = DataGridScrollX()
        let window: NSWindow
        let host: NSHostingView<AnyView>
        /// The rows the next page read answers with, newest first (as Device events sorts).
        var rows: [FixtureRow] {
            get { source.rows }
            set { source.rows = newValue }
        }

        let withJSON: Bool
        private let source: RowSource
        let database: AppDatabase

        /// `withJSON` adds a `data` JSON column (Copy JSON on hover); Device events has none. The `id` column is
        /// shown and pinned, so the frozen column is exercised.
        /// `inTableView` hosts the whole `DataTableView` (breadcrumb, toolbar, footer) around the grid.
        init(
            rowCount: Int = 500, withJSON: Bool = false, inTableView: Bool = false,
            size: CGSize = CGSize(width: 1100, height: 760)
        ) async throws {
            self.withJSON = withJSON
            database = try AppDatabase.inMemory()
            model = try DataModel(runtime: nil, tables: database.userTables, defaults: UITest.defaults())
            let source = RowSource(rows: (0 ..< rowCount)
                .map { Self.row(id: Int64(rowCount - $0), withJSON: withJSON) })
            self.source = source
            let columns = Self.columns(withJSON: withJSON)
            model.pageLoader = { _, _, request in
                let slice = Array(source.rows.dropFirst(request.offset).prefix(request.limit))
                return RowPage(
                    columns: columns, rows: slice, totalCount: 38000, matchingCount: 38000, offset: request.offset
                )
            }
            model.grid.pageSize = 500
            model.resetState(to: Self.table, filters: [])
            await model.reloadPage()
            host = NSHostingView(rootView: inTableView
                ? AnyView(DataTableView(model: model))
                : AnyView(DataGrid(model: model, scroll: scrollX, hover: hover, headerHover: headerHover)))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            await settle()
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("grid probe (first layout):", Counts.now)
            }
        }

        static func columns(withJSON: Bool) -> [ColumnInfo] {
            func column(_ name: String, _ type: ColumnType) -> ColumnInfo {
                ColumnInfo(
                    name: name, declaredType: "TEXT", type: type, isGenerated: name != "id" && name != "data",
                    isPrimaryKey: name == "id"
                )
            }
            let shown = [
                column("id", .number), column("observed_at", .datetime), column("device", .text),
                column("room", .text), column("capability", .text), column("value", .text),
                column("previous", .text), column("kind", .text),
            ]
            return withJSON ? shown + [column("data", .json)] : shown
        }

        static func row(id: Int64, withJSON: Bool = false) -> FixtureRow {
            let rooms = ["Kitchen", "Living Room", "Bedroom", "Hall", "Office"]
            let capabilities = ["temperature", "humidity", "on", "brightness", "motion"]
            let index = Int(id)
            let seconds = index * 7
            let stamp = "2026-11-06T\(seconds / 3600 % 24):\(seconds / 60 % 60):\(seconds % 60)Z"
            var values: [JSONValue] = [
                .number(Double(id)), .string(stamp), .string("Sensor \(index % 23) in the \(rooms[index % 5])"),
                .string(rooms[index % 5]), .string(capabilities[index % 5]), .string("\(20 + index % 9).5"),
                .string("\(19 + index % 9).5"), .string(index % 3 == 0 ? "event" : "sample"),
            ]
            if withJSON {
                values.append(.object(["level": .number(Double(index % 100)), "room": .string(rooms[index % 5])]))
            }
            return FixtureRow(id: id, values: values)
        }

        /// Lets SwiftUI apply pending updates and lays the window out until the grid's counters go quiet
        /// (`HostedSettle`, the wait every hosted table test uses). It suspends rather than spinning the run loop,
        /// so the main queue stays free for the suites running beside it.
        func settle() async {
            await HostedSettle.wait(host: host, window: window) {
                DataGridProbe.grids + DataGridProbe.headers + DataGridProbe.rows + DataGridProbe.cells
                    + DataGridProbe.frozen
            }
        }

        /// Counts the bodies `action` evaluates once the window has settled.
        func count(_ action: () async throws -> Void) async rethrows -> Counts {
            await settle()
            DataGridProbe.reset()
            try await action()
            await settle()
            let counts = Counts.now
            // `GRID_PROBE_PRINT=1 swift test --filter DataGridInvalidation` prints every measurement.
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("grid probe:", counts)
            }
            return counts
        }

        /// Bodies evaluated: grid, header, rows, cells, frozen-cell slots.
        struct Counts: CustomStringConvertible {
            let grids: Int
            let headers: Int
            let rows: Int
            let cells: Int
            let frozen: Int

            @MainActor static var now: Counts {
                Counts(
                    grids: DataGridProbe.grids, headers: DataGridProbe.headers, rows: DataGridProbe.rows,
                    cells: DataGridProbe.cells, frozen: DataGridProbe.frozen
                )
            }

            var description: String {
                "grids \(grids), headers \(headers), rows \(rows), cells \(cells), frozen \(frozen)"
            }
        }

        /// The AppKit scroll view under SwiftUI's two-axis `ScrollView`.
        var scrollView: NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView {
                    return scroll
                }
                return view.subviews.lazy.compactMap(find).first
            }
            return find(host)
        }

        func scroll(to point: CGPoint) {
            guard let scrollView else { return }
            scrollView.contentView.scroll(to: point)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        func close() {
            window.contentView = nil
            window.close()
        }

        @MainActor
        final class RowSource {
            var rows: [FixtureRow]

            init(rows: [FixtureRow]) {
                self.rows = rows
            }
        }
    }
#endif
