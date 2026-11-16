// CustomCapabilityDevicesHostedTests — hosted offscreen like `CustomCapabilitiesHostedTests`: opening a Custom
// capabilities row to its devices (D-135) draws the toggled row and its nested lines only, closing it redraws only the
// row; and in the custom capability sheet the Hidden and Writable labels sit on their switch's line (D-131 note
// 2026-11-16), read through `SheetRowProbe`.

#if canImport(AppKit) && DEBUG
    import AppKit
    import DeviceKit
    import FlowServices
    @testable import FlowUI
    import Foundation
    import SwiftUI
    import Testing

    /// Part of the serialized section-grid suite: every hosted table counts bodies through the one global probe.
    extension SectionGridInvalidationTests {
        @MainActor
        private final class Hosted {
            let window: NSWindow
            let host: NSHostingView<AnyView>

            init(_ view: some View, size: CGSize) {
                host = NSHostingView(rootView: AnyView(view))
                window = NSWindow(
                    contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                    backing: .buffered, defer: false
                )
                window.isReleasedWhenClosed = false
                window.contentView = host
                host.frame = CGRect(origin: .zero, size: size)
            }

            func settle() async {
                await HostedSettle.wait(host: host, window: window)
            }

            func count(_ action: () -> Void) async -> Int {
                await settle()
                SectionGridProbe.reset()
                action()
                await settle()
                return SectionGridProbe.rows
            }

            func close() {
                window.contentView = nil
                window.close()
            }
        }

        @Test("Custom capabilities: opening a row draws it and its device lines only; closing redraws the row only")
        func customCapabilitiesExpansion() async {
            let fake = CapabilityFixtures.FakeService(
                listings: [CapabilityFixtures.listing(CapabilityFixtures.consumptionAlias)],
                devices: CapabilityFixtures.devices
            )
            let model = await CapabilityFixtures.model(fake)
            let hosted = Hosted(
                CustomCapabilitiesContent(model: model, filterPresentation: .constant(TableFilterPresentation())),
                size: CGSize(width: 1000, height: 520)
            )
            defer { hosted.close() }
            let devices = model.deviceRows(of: CapabilityFixtures.consumptionID).count
            #expect(devices == 3)
            let opened = await hosted.count { model.expandedIDs.insert(CapabilityFixtures.consumptionID) }
            // The row (its chevron turns), the nested title line and one line per device; no other row.
            #expect(opened >= 1 + 1 + devices && opened <= 2 + 1 + devices, "\(opened)")
            let selected = await hosted.count { model.selection = CapabilityFixtures.counterID }
            #expect(selected == 1, "a selection elsewhere redraws no nested line: \(selected)")
            let closed = await hosted.count { model.expandedIDs.remove(CapabilityFixtures.consumptionID) }
            #expect(closed == 1, "\(closed)")
        }

        @Test("Custom capability sheet: the Hidden and Writable labels sit on their switch's line")
        func customCapabilitySheetSwitchRows() async throws {
            let fake = CapabilityFixtures.FakeService(
                listings: [CapabilityFixtures.listing(CapabilityFixtures.consumptionAlias)],
                devices: CapabilityFixtures.devices
            )
            let model = await CapabilityFixtures.model(fake)
            var row = try #require(model.row(CapabilityFixtures.consumptionID))
            // Enough devices that the Used-by line cannot fit one line of the 440 pt sheet.
            row.devices = (1 ... 9).map { index in
                CapabilityAliasDeviceValue(
                    deviceID: CapabilityFixtures.id(index), deviceName: "Workshop bench plug \(index)", value: nil
                )
            }
            SheetRowProbe.frames = [:]
            let hosted = Hosted(
                CustomCapabilitySheet(
                    row: row, otherNames: [], usage: nil, focusWritable: true, onCancel: {}, onSave: { _ in nil }
                ),
                size: CGSize(width: 480, height: 900)
            )
            defer { hosted.close() }
            await hosted.settle()
            for name in ["Hidden", "Writable"] {
                let frames = try #require(SheetRowProbe.frames[name], "\(name) row drew")
                let label = try #require(frames[.label])
                let control = try #require(frames[.control])
                #expect(
                    label.midY > control.minY && label.midY < control.maxY,
                    "\(name): label \(label) is on the switch's line \(control)"
                )
            }
            // The footer: the Used-by line (one line, however many devices) above the buttons, never under them.
            let footer = try #require(SheetRowProbe.frames["Used by"])
            let usedBy = try #require(footer[.label])
            let buttons = try #require(footer[.control])
            #expect(usedBy.maxY <= buttons.minY, "Used by \(usedBy) sits above the buttons \(buttons)")
            #expect(usedBy.height < buttons.height, "one line: \(usedBy)")
        }
    }
#endif
