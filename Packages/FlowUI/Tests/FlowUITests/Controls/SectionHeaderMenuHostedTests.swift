// SectionHeaderMenuHostedTests — the D-106 header menus on hosted section tables, offscreen as in `SectionGridHarness`,
// counting bodies with `SectionGridProbe`: hovering a header with its menu button redraws no row; opening and closing
// a menu redraws no row and no grid; applying a filter builds only the rows the new row set brings on screen. The
// Devices table is hosted the way `DevicesView` hosts it (`.tableHeaderMenuHost` around it); Credentials through its
// content view. Waits settle until three passes evaluate nothing (bounded at about 2 s), never a fixed sleep alone.

#if canImport(AppKit) && DEBUG
    import AppKit
    import DeviceKit
    import FlowServices
    import FlowStore
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    @MainActor
    private final class HeaderMenuHarness {
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: some View, size: CGSize) async {
            host = NSHostingView(rootView: AnyView(view))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
            await settle()
        }

        private var evaluated: Int {
            SectionGridProbe.grids + SectionGridProbe.headerCells + SectionGridProbe.rows
                + DevicesTableProbe.lastSeenCells
        }

        /// At least four passes, then until three passes in a row evaluate no body (bounded at about 2 s).
        func settle() async {
            var quiet = 0
            for pass in 0 ..< 100 {
                let before = evaluated
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                quiet = evaluated == before ? quiet + 1 : 0
                if pass >= 3, quiet >= 3 {
                    return
                }
            }
        }

        /// Waits (bounded at about 5 s) until `condition` holds.
        func wait(until condition: () -> Bool) async -> Bool {
            for _ in 0 ..< 250 {
                if condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            return condition()
        }

        struct Counts: CustomStringConvertible {
            let grids: Int
            let headerCells: Int
            let rows: Int

            var description: String {
                "grids \(grids), header cells \(headerCells), rows \(rows)"
            }
        }

        func count(_ action: () -> Void) async -> Counts {
            await settle()
            SectionGridProbe.reset()
            DevicesTableProbe.reset()
            action()
            await settle()
            let counts = Counts(
                grids: SectionGridProbe.grids, headerCells: SectionGridProbe.headerCells, rows: SectionGridProbe.rows
            )
            if ProcessInfo.processInfo.environment["GRID_PROBE_PRINT"] != nil {
                print("header menu probe:", counts)
            }
            return counts
        }

        func resize(to size: CGSize) {
            window.setContentSize(size)
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
        }

        func close() {
            window.contentView = nil
            window.close()
        }
    }

    /// The columns each menu asked for values of.
    @MainActor
    private final class MenuSwapLog {
        var queries: [String] = []
    }

    /// Two header buttons under one host (the reviewer's probe H1).
    private struct TwoHeaderButtons: View {
        let center: TableHeaderMenuCenter
        let log: MenuSwapLog

        var body: some View {
            VStack {
                HStack {
                    ForEach(["a", "b"], id: \.self) { id in
                        TableHeaderMenuButton(
                            column: TableFilterColumn(id: id, title: id, type: .text), isHeaderHovered: true,
                            sort: TableHeaderSort.none, filters: [],
                            values: { [log] query in
                                await MainActor.run { log.queries.append(query.column) }
                                return TableValueList(
                                    items: [TableValueItem(value: "\(id)-value", count: 1)], distinctCount: 1,
                                    isCapped: false, rowCount: 1
                                )
                            },
                            onSort: { _ in }, onApply: { _ in }
                        )
                    }
                }
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .tableHeaderMenuHost(center)
        }
    }

    /// The Devices table as `DevicesView` hosts it: the header menus drawn over it.
    private struct HostedDevicesTable: View {
        let devices: DevicesModel
        let hover: SectionGridHeaderHover

        var body: some View {
            DevicesTable(devices: devices, hover: hover)
                .tableHeaderMenuHost(devices.headerMenus)
        }
    }

    @MainActor
    private struct HostedDevices {
        let model: DevicesModel
        let hover: SectionGridHeaderHover
        let harness: HeaderMenuHarness
    }

    /// Part of the serialized section-grid suite: every hosted grid test counts bodies through the one global
    /// `SectionGridProbe`, so they must not run beside each other.
    extension SectionGridInvalidationTests {
        private func devicesWithMenus() async -> HostedDevices {
            SectionGridProbe.reset()
            DevicesTableProbe.reset()
            let devices = (0 ..< 60).map(DevicesTableHarness.device) + (0 ..< 3).map(DevicesTableHarness.other)
            let model = DevicesTableTests.model(devices)
            let hover = SectionGridHeaderHover()
            let harness = await HeaderMenuHarness(
                HostedDevicesTable(devices: model, hover: hover), size: CGSize(width: 1300, height: 760)
            )
            return HostedDevices(model: model, hover: hover, harness: harness)
        }

        @Test("Devices header menu: a hover over a header with its button redraws that header cell, no row")
        func devicesMenuHover() async {
            let hosted = await devicesWithMenus()
            let (hover, harness) = (hosted.hover, hosted.harness)
            defer { harness.close() }
            let counts = await harness.count { hover.pointer(true, over: "room") }
            #expect(counts.grids == 0 && counts.rows == 0, "\(counts)")
            #expect(counts.headerCells == 1, "the hovered cell, once: \(counts)")
            let left = await harness.count { hover.pointer(false, over: "room") }
            #expect(left.grids == 0 && left.rows == 0 && left.headerCells == 1, "\(left)")
        }

        @Test("Devices header menu: opening and closing a menu redraws no grid and no row")
        func devicesMenuOpenClose() async {
            let hosted = await devicesWithMenus()
            let (model, harness) = (hosted.model, hosted.harness)
            defer { harness.close() }
            var asked = false
            let opened = await harness.count { asked = model.headerMenus.requestOpen("room") }
            #expect(asked, "the Room button is on screen and answers a chip's request")
            let isOpen = await harness.wait { model.headerMenus.openColumn == "room" }
            #expect(isOpen, "the Room menu opened")
            #expect(opened.grids == 0 && opened.rows == 0 && opened.headerCells == 0, "\(opened)")
            let closed = await harness.count { model.headerMenus.dismiss() }
            #expect(model.headerMenus.openColumn == nil)
            #expect(closed.grids == 0 && closed.rows == 0 && closed.headerCells == 0, "\(closed)")
        }

        @Test("Devices header menu: a window resize closes the open menu (it was placed in the old frame)")
        func devicesMenuWindowResize() async {
            let hosted = await devicesWithMenus()
            let (model, harness) = (hosted.model, hosted.harness)
            defer { harness.close() }
            #expect(model.headerMenus.requestOpen("room"))
            let isOpen = await harness.wait { model.headerMenus.openColumn == "room" }
            #expect(isOpen, "the Room menu opened")
            harness.resize(to: CGSize(width: 1300, height: 600))
            let closed = await harness.wait { model.headerMenus.openColumn == nil }
            #expect(closed, "the resize closed the menu")
        }

        @Test("Devices header menu: the open menu closes when its column leaves the table")
        func devicesMenuColumnLeaves() async {
            let hosted = await devicesWithMenus()
            let (model, harness) = (hosted.model, hosted.harness)
            defer { harness.close() }
            #expect(model.headerMenus.requestOpen("type"))
            let isOpen = await harness.wait { model.headerMenus.openColumn == "type" }
            #expect(isOpen, "the Type menu opened")
            model.tableWidth = DesignTokens.Metrics.devicesNarrowWidth - 1
            let closed = await harness.wait { model.headerMenus.openColumn == nil }
            #expect(closed, "Type left the table and its menu closed")
        }

        @Test("review H1: a menu opened over another column's starts from its own column, not the previous menu's")
        func menuSwap() async {
            let center = TableHeaderMenuCenter()
            let log = MenuSwapLog()
            let harness = await HeaderMenuHarness(
                TwoHeaderButtons(center: center, log: log), size: CGSize(width: 700, height: 600)
            )
            defer { harness.close() }
            #expect(center.requestOpen("a"))
            let askedA = await harness.wait { log.queries.contains("a") }
            #expect(askedA, "column a's menu asked for a's values: \(log.queries)")
            log.queries = []
            #expect(center.requestOpen("b"), "b's button answers without a's menu closing first")
            let askedB = await harness.wait { log.queries.contains("b") }
            #expect(center.openColumn == "b")
            #expect(askedB, "the menu now is b's own (it asks for b's values): \(log.queries)")
            #expect(!log.queries.contains("a"))
        }

        @Test("Devices header menu: a hidden column's chip falls back to the Filter editor")
        func devicesMenuHiddenColumn() async {
            let hosted = await devicesWithMenus()
            let (model, harness) = (hosted.model, hosted.harness)
            defer { harness.close() }
            #expect(!model.headerMenus.requestOpen("capability"), "Capability has no header")
            #expect(model.headerMenus.requestOpen("type"), "Type shows at 1300 pt")
            model.headerMenus.clearRequest()
            model.tableWidth = DesignTokens.Metrics.devicesNarrowWidth - 1
            let unregistered = await harness.wait { !model.headerMenus.requestOpen("type") }
            #expect(unregistered, "narrow: Type leaves and its chip opens the editor")
        }

        @Test("Devices header menu: Apply builds only the rows the new row set brings on screen")
        func devicesMenuApply() async {
            let hosted = await devicesWithMenus()
            let (model, harness) = (hosted.model, hosted.harness)
            defer { harness.close() }
            let counts = await harness.count {
                model.replaceFilters(on: "room", with: [RowFilter(column: "room", op: .isAnyOf, values: ["Kitchen"])])
            }
            #expect(model.visibleGroups.main.count == 12)
            #expect(counts.grids == 1, "\(counts)")
            // The twelve Kitchen lamps: those already on screen stay as they were, the others are built once.
            #expect(counts.rows <= 12, "\(counts)")
            let cleared = await harness.count { model.replaceFilters(on: "room", with: []) }
            #expect(cleared.rows < 60, "back to a screenful, not the list: \(cleared)")
        }

        @Test("Credentials header menu: opening and closing a menu redraws no row")
        func credentialsMenuOpenClose() async throws {
            let model = try CredentialsModel(
                secretStore: InMemorySecretStore(), repository: CredentialRepository(database: AppDatabase.inMemory())
            )
            for name in ["alpha", "beta", "gamma"] {
                _ = await model.create(name: name, kind: .apiKey, secret: "example", note: nil)
            }
            SectionGridProbe.reset()
            let harness = await HeaderMenuHarness(
                CredentialsContentView(model: model, now: Date(), onOpenUse: { _ in }, announce: { _ in }),
                size: CGSize(width: 900, height: 500)
            )
            defer { harness.close() }
            let opened = await harness.count { _ = model.headerMenus.requestOpen("kind") }
            let isOpen = await harness.wait { model.headerMenus.openColumn == "kind" }
            #expect(isOpen, "the Kind menu opened")
            #expect(opened.grids == 0 && opened.rows == 0, "\(opened)")
            let closed = await harness.count { model.headerMenus.dismiss() }
            #expect(closed.grids == 0 && closed.rows == 0, "\(closed)")
        }
    }
#endif
