// DataGridInvalidationTests — how much of the Data grid a hover, a scroll, a selection or a live reload rebuilds,
// counted in view bodies (`DataGridProbe`) over the hosted 500-row page of `DataGridHarness` (2026-11-06: before the
// fix, a hover or a horizontal scroll tick re-ran every materialised row, about 52 rows and 416 cells per change, and a
// live row arriving rebuilt every visible cell). Bounds are counts with headroom, never times.

#if canImport(AppKit) && DEBUG
    import FlowStore
    @testable import FlowUI
    import Foundation
    import Testing

    /// Nested in the serialized section-grid suite (`.serialized` applies to nested suites): `DataGridProbe` is
    /// global and the dashboard's table panel and the editor's Rows grid draw `DataGridCell` too, so a hosted
    /// dashboard test running beside this suite would add its cells to these counts.
    extension SectionGridInvalidationTests {
        @Suite("Data grid invalidation (500 rows)", .timeLimit(.minutes(2)))
        @MainActor
        struct DataGridInvalidationTests {
            private func harness(withJSON: Bool = false, inTableView: Bool = false) async throws -> DataGridHarness {
                DataGridProbe.reset()
                return try await DataGridHarness(withJSON: withJSON, inTableView: inTableView)
            }

            @Test("the first layout builds about a screenful of rows, not the page")
            func firstLayoutIsLazy() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let built = DataGridHarness.Counts.now
                #expect(built.rows > 0, "the grid drew rows: \(built)")
                #expect(built.rows < 80, "a 760 pt window shows about 26 of 500 rows: \(built)")
                #expect(harness.scrollView != nil, "the grid scrolls in an AppKit scroll view")
            }

            @Test("a hover change redraws no row when no cell has a Copy JSON button")
            func hoverWithoutJSON() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let counts = await harness.count {
                    harness.hover.pointer(true, over: .row(497))
                    harness.hover.pointer(false, over: .row(497))
                    harness.hover.pointer(true, over: .row(496))
                }
                #expect(counts.grids == 0 && counts.rows == 0, "\(counts)")
            }

            @Test("a hover change redraws only the rows the pointer left and entered")
            func hoverWithJSON() async throws {
                let harness = try await harness(withJSON: true)
                defer { harness.close() }
                _ = await harness.count { harness.hover.pointer(true, over: .row(497)) }
                let counts = await harness.count { harness.hover.pointer(true, over: .row(496)) }
                #expect(counts.grids == 0, "\(counts)")
                #expect(counts.rows <= 2, "\(counts)")
                #expect(counts.rows > 0, "the hovered row shows Copy JSON: \(counts)")
            }

            @Test("a horizontal scroll tick moves only the frozen column")
            func horizontalScroll() async throws {
                let harness = try await harness()
                defer { harness.close() }
                for x in [40.0, 80, 120] {
                    let counts = await harness.count { harness.scroll(to: CGPoint(x: x, y: 0)) }
                    #expect(harness.scrollX.x > 0, "the grid scrolled sideways")
                    #expect(counts.grids == 0 && counts.rows == 0 && counts.cells == 0, "\(counts)")
                    #expect(counts.frozen < 80, "one frozen slot per drawn row and the header: \(counts)")
                }
            }

            @Test("scrolling down a screen builds the rows that come into view, not the page")
            func verticalScroll() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let counts = await harness.count { harness.scroll(to: CGPoint(x: 0, y: 700)) }
                #expect(counts.grids == 0, "\(counts)")
                #expect(counts.rows < 80, "\(counts)")
            }

            @Test("selecting a row redraws the rows whose selection changed")
            func selection() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let first = await harness.count { harness.model.select(498) }
                #expect(first.rows <= 1, "\(first)")
                let second = await harness.count { harness.model.select(495) }
                #expect(second.rows <= 2, "\(second)")
                let extended = await harness.count { harness.model.select(493, extend: true) }
                #expect(extended.rows <= 2, "rows 494 and 493 join: \(extended)")
            }

            @Test("a live reload that reads the same page redraws nothing")
            func identicalReload() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let counts = await harness.count { await harness.model.reloadPage() }
                #expect(counts.grids == 0 && counts.rows == 0 && counts.cells == 0, "\(counts)")
            }

            @Test("a live reload with one new row at the top builds that row only")
            func newRowOnTop() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let counts = await harness.count {
                    harness.rows.insert(DataGridHarness.row(id: 501), at: 0)
                    await harness.model.reloadPage()
                }
                #expect(counts.grids <= 1, "\(counts)")
                #expect(counts.rows <= 2, "the new row (and at most one row sliding into the prefetch): \(counts)")
                #expect(harness.model.page?.rows.first?.id == 501)
            }

            @Test("new device-log stats redraw the table's breadcrumb and footer, not the grid")
            func statsReloadInTableView() async throws {
                let harness = try await harness(inTableView: true)
                defer { harness.close() }
                #expect(DataGridHarness.Counts.now.rows > 0, "the table view drew the grid")
                let counts = await harness.count {
                    harness.model.deviceLogStats = DeviceLogStats(
                        rows: 38001,
                        bytes: 1_000_000,
                        oldest: nil,
                        newest: Date()
                    )
                }
                #expect(counts.grids == 0 && counts.rows == 0, "\(counts)")
                let reload = await harness.count { await harness.model.reloadPage() }
                #expect(reload.grids == 0 && reload.rows == 0, "an unchanged page inside the table view: \(reload)")
            }

            @Test("hovering a header redraws no row and not the grid (D-106: only the header buttons)")
            func headerHover() async throws {
                let harness = try await harness()
                defer { harness.close() }
                let counts = await harness.count {
                    harness.headerHover.pointer(true, over: "room")
                    harness.headerHover.pointer(false, over: "room")
                    harness.headerHover.pointer(true, over: "capability")
                }
                #expect(counts.grids == 0 && counts.rows == 0 && counts.cells == 0, "\(counts)")
                #expect(counts.headers == 0, "the header row itself is not rebuilt: \(counts)")
            }

            @Test("opening and closing a header menu redraws no row and not the grid (D-106)")
            func openHeaderMenu() async throws {
                let harness = try await harness(inTableView: true)
                defer { harness.close() }
                harness.model.valueLoader = { _ in
                    TableValueList(
                        items: [
                            TableValueItem(value: "Kitchen", count: 100),
                            TableValueItem(value: "Hall", count: 100),
                        ],
                        distinctCount: 2, isCapped: false, rowCount: 200
                    )
                }
                let center = harness.model.headerMenus
                let opened = await harness.count {
                    #expect(center.requestOpen("room"), "the room header's button is on screen")
                }
                #expect(center.openColumn == "room", "the button answered the request")
                #expect(opened.grids == 0 && opened.rows == 0 && opened.cells == 0, "\(opened)")
                #expect(opened.headers == 0, "the header row is not rebuilt: \(opened)")
                let closed = await harness.count { center.dismiss() }
                #expect(center.openColumn == nil)
                #expect(closed.grids == 0 && closed.rows == 0 && closed.cells == 0, "\(closed)")
                #expect(closed.headers == 0, "the header row is not rebuilt: \(closed)")
            }

            @Test("query mode draws its result rows and a selection change there redraws none")
            func queryMode() async throws {
                let harness = try await harness()
                defer { harness.close() }
                try await DataPreview.seed(harness.database.userTables)
                // The switch is settled on its own: it replaces the page's scroll view (its rows are evaluated once
                // more as they leave), and whether that lands inside the count used to depend on whether a frame
                // was drawn before the query's answer (it was alone, it was not under a loaded parallel run).
                harness.model.setQueryMode(true)
                harness.model.queryText = "SELECT * FROM user_readings"
                let shown = await harness.count { await harness.model.runQuery() }
                #expect(harness.model.queryResult?.rows.count == 48)
                #expect(shown.rows > 0 && shown.rows < 80, "\(shown)")
                let selected = await harness.count { harness.model.selection = [3] }
                #expect(selected.rows == 0, "\(selected)")
            }
        }
    }
#endif
