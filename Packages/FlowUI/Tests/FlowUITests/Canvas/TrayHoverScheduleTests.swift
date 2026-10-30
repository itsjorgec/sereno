import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("TrayHoverSchedule")
struct TrayHoverScheduleTests {
    private let notifyFrame = CGRect(x: 7, y: 300, width: 30, height: 30)
    private let delayFrame = CGRect(x: 7, y: 200, width: 30, height: 30)

    private func showing() -> TrayHoverSchedule {
        var schedule = TrayHoverSchedule()
        _ = schedule.handle(.entered(.notify, notifyFrame))
        return schedule
    }

    @Test func enteringShowsTheCardAtOnceWithTheTileFrame() {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(.entered(.notify, notifyFrame)) == [.show(.notify, notifyFrame)])
        #expect(schedule.phase == .showing(.notify, notifyFrame))
    }

    @Test func movingOntoATileWhileIdleShowsAtOnce() {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(.moved(.delay, delayFrame)) == [.show(.delay, delayFrame)])
        #expect(schedule.phase == .showing(.delay, delayFrame))
    }

    @Test func movingWhileShownSwitchesAtOnce() {
        var schedule = showing()
        #expect(schedule.handle(.moved(.delay, delayFrame)) == [.show(.delay, delayFrame)])
        #expect(schedule.phase == .showing(.delay, delayFrame))
    }

    @Test func enteringAnotherTileWhileShownSwitchesAtOnce() {
        var schedule = showing()
        #expect(schedule.handle(.entered(.delay, delayFrame)) == [.show(.delay, delayFrame)])
    }

    @Test func reportingTheShownTileAgainDoesNothing() {
        var schedule = showing()
        #expect(schedule.handle(.moved(.notify, notifyFrame)).isEmpty)
        #expect(schedule.handle(.entered(.notify, notifyFrame)).isEmpty)
    }

    @Test(arguments: [TrayHoverSchedule.Event.exited, .clicked, .dragStarted, .escape])
    func dismissingWhileShownHides(event: TrayHoverSchedule.Event) {
        var schedule = showing()
        #expect(schedule.handle(event) == [.hide])
        #expect(schedule.phase == .idle)
    }

    @Test(arguments: [TrayHoverSchedule.Event.exited, .clicked, .dragStarted, .escape])
    func dismissingWhileIdleDoesNothing(event: TrayHoverSchedule.Event) {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(event).isEmpty)
        #expect(schedule.phase == .idle)
    }

    @Test func afterAClickTheNextTileShowsAtOnce() {
        var schedule = showing()
        _ = schedule.handle(.clicked)
        #expect(schedule.handle(.moved(.delay, delayFrame)) == [.show(.delay, delayFrame)])
    }
}
