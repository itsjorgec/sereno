import CoreGraphics
import FlowEngine
@testable import FlowUI
import Testing

@Suite("TrayHoverSchedule")
struct TrayHoverScheduleTests {
    private let notifyFrame = CGRect(x: 7, y: 300, width: 30, height: 30)
    private let delayFrame = CGRect(x: 7, y: 200, width: 30, height: 30)

    private func pending() -> TrayHoverSchedule {
        var schedule = TrayHoverSchedule()
        _ = schedule.handle(.entered(.notify, notifyFrame))
        return schedule
    }

    private func showing() -> TrayHoverSchedule {
        var schedule = pending()
        _ = schedule.handle(.timerFired)
        return schedule
    }

    @Test func delayIs250Milliseconds() {
        #expect(TrayHoverSchedule.delay == .milliseconds(250))
    }

    @Test func enteringArmsTheTimerWithoutShowing() {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(.entered(.notify, notifyFrame)) == [.schedule(delay: .milliseconds(250))])
        #expect(schedule.phase == .pending(.notify, notifyFrame))
    }

    @Test func movingOntoATileWhileIdleArmsTheTimer() {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(.moved(.delay, delayFrame)) == [.schedule(delay: .milliseconds(250))])
        #expect(schedule.phase == .pending(.delay, delayFrame))
    }

    @Test func timerFireShowsTheCard() {
        var schedule = pending()
        #expect(schedule.handle(.timerFired) == [.show(.notify, notifyFrame)])
        #expect(schedule.phase == .showing(.notify, notifyFrame))
    }

    @Test func movingBeforeTheTimerFiresRetargetsWithoutRearming() {
        var schedule = pending()
        #expect(schedule.handle(.moved(.delay, delayFrame)).isEmpty)
        #expect(schedule.handle(.timerFired) == [.show(.delay, delayFrame)])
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
    }

    @Test(arguments: [TrayHoverSchedule.Event.exited, .clicked, .dragStarted, .escape])
    func dismissingWhilePendingCancelsTheTimer(event: TrayHoverSchedule.Event) {
        var schedule = pending()
        #expect(schedule.handle(event) == [.cancelTimer])
        #expect(schedule.phase == .idle)
        #expect(schedule.handle(.timerFired).isEmpty)
    }

    @Test(arguments: [TrayHoverSchedule.Event.exited, .clicked, .dragStarted, .escape])
    func dismissingWhileShownHides(event: TrayHoverSchedule.Event) {
        var schedule = showing()
        #expect(schedule.handle(event) == [.hide])
        #expect(schedule.phase == .idle)
    }

    @Test(arguments: [TrayHoverSchedule.Event.exited, .clicked, .dragStarted, .escape, .timerFired])
    func dismissingWhileIdleDoesNothing(event: TrayHoverSchedule.Event) {
        var schedule = TrayHoverSchedule()
        #expect(schedule.handle(event).isEmpty)
        #expect(schedule.phase == .idle)
    }

    @Test func staleTimerWhileShownDoesNothing() {
        var schedule = showing()
        #expect(schedule.handle(.timerFired).isEmpty)
        #expect(schedule.phase == .showing(.notify, notifyFrame))
    }

    @Test func afterAClickTheNextTileReArmsTheDelay() {
        var schedule = showing()
        _ = schedule.handle(.clicked)
        #expect(schedule.handle(.moved(.delay, delayFrame)) == [.schedule(delay: .milliseconds(250))])
    }
}
