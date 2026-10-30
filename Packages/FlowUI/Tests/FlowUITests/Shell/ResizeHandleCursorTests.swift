@testable import FlowUI
import Foundation
import Testing

/// Records `setCursor` calls; everything else is the unsupported default.
@MainActor
private final class CursorRecordingHost: HostServices {
    let status = HostStatus()
    var onStatusChange: (@MainActor (HostStatus) -> Void)?
    var onSettingsRequested: (@MainActor () -> Void)?
    private(set) var cursors: [ResizeCursor?] = []

    func refreshLoginItem() {}
    func setLoginItem(_: Bool) throws {}
    func openLoginItemsSettings() {}
    func setMenuBarMode(_: Bool) {}
    func setShowInDock(_: Bool) {}
    func setKeepAwake(_: Bool) {}
    func setCursor(_ cursor: ResizeCursor?) {
        cursors.append(cursor)
    }
}

@MainActor
@Suite("Resize handle cursor (D-28, slice 7c)")
struct ResizeHandleCursorTests {
    /// Drives a request the way `ResizeHandle` does and forwards every command to `host`.
    private func drive(
        _ orientation: ResizeHandle.Orientation,
        _ events: [(inout ResizeCursorRequest) -> ResizeCursorRequest.Command?],
        host: CursorRecordingHost
    ) {
        var request = ResizeCursorRequest(orientation)
        for event in events {
            event(&request)?.perform(host.setCursor)
        }
    }

    @Test(arguments: [
        (ResizeHandle.Orientation.vertical, ResizeCursor.columnResize),
        (ResizeHandle.Orientation.horizontal, ResizeCursor.rowResize),
    ])
    func hoverAsksForTheCursorOnEveryMoveThenRestoresTheArrow(
        orientation: ResizeHandle.Orientation, expected: ResizeCursor
    ) {
        let host = CursorRecordingHost()
        drive(orientation, [
            { $0.hoverChanged(true) },
            { $0.hoverChanged(true) },
            { $0.hoverChanged(false) },
        ], host: host)
        #expect(host.cursors == [expected, expected, nil])
    }

    @Test(arguments: [
        (ResizeHandle.Orientation.vertical, ResizeCursor.columnResize),
        (ResizeHandle.Orientation.horizontal, ResizeCursor.rowResize),
    ])
    func dragKeepsTheCursorAfterTheHoverEndsAndReleasesItWithTheDrag(
        orientation: ResizeHandle.Orientation, expected: ResizeCursor
    ) {
        let host = CursorRecordingHost()
        drive(orientation, [
            { $0.hoverChanged(true) },
            { $0.dragChanged(true) },
            { $0.hoverChanged(false) }, // the pointer outruns the 6 pt strip
            { $0.dragChanged(true) },
            { $0.dragChanged(false) },
        ], host: host)
        #expect(host.cursors == [expected, expected, expected, expected, nil])
    }

    @Test
    func dragEndingUnderThePointerKeepsTheCursorUntilTheHoverEnds() {
        let host = CursorRecordingHost()
        drive(.vertical, [
            { $0.hoverChanged(true) },
            { $0.dragChanged(true) },
            { $0.dragChanged(false) },
            { $0.hoverChanged(false) },
        ], host: host)
        #expect(host.cursors == [.columnResize, .columnResize, .columnResize, nil])
    }

    @Test
    func idleHandleNeverTouchesTheCursor() {
        let host = CursorRecordingHost()
        drive(.horizontal, [
            { $0.hoverChanged(false) },
            { $0.dragChanged(false) },
            { $0.reset() },
        ], host: host)
        #expect(host.cursors.isEmpty)
    }

    @Test
    func disappearingMidDragRestoresTheArrowOnce() {
        let host = CursorRecordingHost()
        drive(.vertical, [
            { $0.dragChanged(true) },
            { $0.reset() },
            { $0.reset() },
        ], host: host)
        #expect(host.cursors == [.columnResize, nil])
    }

    @Test
    func noHostServicesIgnoresTheCursor() {
        let services: any HostServices = NoHostServices()
        services.setCursor(.columnResize)
        services.setCursor(nil)
        #expect(services.status == HostStatus())
    }
}
