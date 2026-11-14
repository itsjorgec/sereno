// CalendarHostedTests — the date-time picker and the Custom time range sheet (D-121), hosted offscreen in an
// `NSHostingView` inside a never-shown `NSWindow` and read through `CalendarProbe` (DEBUG), which records what the
// popover drew and presses a day cell's own action as a click would: the popover shows the selected month with
// 42 labelled days, clicking a day moves the selection there at the same time, ‹ › change the month shown without
// changing the selection, and the sheet's Apply is off (with its line) unless From is before To. Waits are bounded
// polls, never a fixed sleep alone.

#if canImport(AppKit) && DEBUG
    import AppKit
    import FlowFormat
    @testable import FlowUI
    import Foundation
    import Observation
    import SwiftUI
    import Testing

    @MainActor
    @Observable
    private final class CalendarSelection {
        var date: Date
        var applied = 0
        var cancelled = 0

        init(_ date: Date) {
            self.date = date
        }
    }

    private struct CalendarFixture: View {
        @Bindable var selection: CalendarSelection
        let now: Date
        let calendar: Calendar

        var body: some View {
            CalendarPopover(
                selection: $selection.date, onApply: { selection.applied += 1 }, onCancel: { selection.cancelled += 1 },
                now: now, calendar: calendar
            )
        }
    }

    @MainActor
    private final class OffscreenHost {
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(_ view: some View, size: CGSize) {
            CalendarProbe.reset()
            host = NSHostingView(rootView: AnyView(view))
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.frame = CGRect(origin: .zero, size: size)
        }

        /// Waits (bounded at about 4 s) until `condition` holds, laying the window out every 20 ms.
        func wait(until condition: () -> Bool) async -> Bool {
            for _ in 0 ..< 200 {
                if condition() {
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
                host.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            }
            return condition()
        }

        func close() {
            window.contentView = nil
            window.close()
            CalendarProbe.reset()
        }
    }

    @Suite("Date-time picker, hosted", .serialized)
    @MainActor
    struct CalendarHostedTests {
        static let calendar = CalendarMonth.calendar(
            locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "America/Chicago") ?? .gmt
        )

        static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
            try #require(calendar.date(from: DateComponents(
                year: year, month: month, day: day, hour: hour, minute: minute
            )))
        }

        private func popover(_ selection: CalendarSelection) throws -> OffscreenHost {
            try OffscreenHost(
                CalendarFixture(selection: selection, now: Self.date(2026, 11, 13, 9), calendar: Self.calendar),
                size: CGSize(width: 320, height: 400)
            )
        }

        @Test("the popover shows the selected month; clicking a day selects it at the same time and closes nothing")
        func pickDay() async throws {
            let selection = try CalendarSelection(Self.date(2026, 11, 6, 23, 27))
            let hosted = try popover(selection)
            defer { hosted.close() }
            #expect(await hosted.wait { CalendarProbe.title == "November 2026" })
            #expect(await hosted.wait { CalendarProbe.days.count == 42 })
            #expect(CalendarProbe.days["Friday, November 6, 2026"] != nil)
            #expect(CalendarProbe.days["Sunday, November 1, 2026"] != nil)
            #expect(CalendarProbe.days["Saturday, December 12, 2026"] != nil)
            let tenth = try #require(CalendarProbe.days["Tuesday, November 10, 2026"])
            #expect(tenth.isEnabled)
            tenth.press()
            let picked = try Self.date(2026, 11, 10, 23, 27)
            #expect(await hosted.wait { selection.date == picked })
            #expect(selection.applied == 0)
            #expect(selection.cancelled == 0)
        }

        @Test("‹ › change the month shown, not the selection; a day there moves the selection, time kept")
        func changeMonth() async throws {
            let start = try Self.date(2026, 11, 6, 8, 5)
            let selection = CalendarSelection(start)
            let hosted = try popover(selection)
            defer { hosted.close() }
            #expect(await hosted.wait { CalendarProbe.nextMonth != nil })
            CalendarProbe.nextMonth?()
            #expect(await hosted.wait { CalendarProbe.title == "December 2026" })
            #expect(selection.date == start)
            let christmas = try #require(await {
                _ = await hosted.wait { CalendarProbe.days["Friday, December 25, 2026"] != nil }
                return CalendarProbe.days["Friday, December 25, 2026"]
            }())
            christmas.press()
            let picked = try Self.date(2026, 12, 25, 8, 5)
            #expect(await hosted.wait { selection.date == picked })
            CalendarProbe.previousMonth?()
            #expect(await hosted.wait { CalendarProbe.title == "November 2026" })
            #expect(selection.date == picked)
        }

        @Test("the Custom time range sheet opens on the range in use with Apply on and no line")
        func applyGate() async throws {
            let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
            await model.load()
            let custom = try #require(DashboardTimeRange.custom(
                between: Self.date(2026, 11, 6, 9), and: Self.date(2026, 11, 6, 17)
            ))
            model.setTimeRange(custom)
            let hosted = OffscreenHost(CustomRangeSheet(model: model), size: CGSize(width: 480, height: 300))
            defer { hosted.close() }
            #expect(await hosted.wait { CalendarProbe.sheetCanApply != nil })
            #expect(CalendarProbe.sheetCanApply == true)
            #expect(!CalendarProbe.sheetShowsOrderProblem)
        }

        @Test("Apply is off and the line shows when From equals To or comes after it")
        func applyRefused() async throws {
            let model = DashboardModel(store: InMemoryDashboardStore(), autosaveDelay: nil)
            await model.load()
            for ends in try [
                (Self.date(2026, 11, 6, 9), Self.date(2026, 11, 6, 9)),
                (Self.date(2026, 11, 6, 17), Self.date(2026, 11, 6, 9)),
            ] {
                let hosted = OffscreenHost(
                    CustomRangeSheet(model: model, ends: (from: ends.0, to: ends.1)),
                    size: CGSize(width: 480, height: 300)
                )
                #expect(await hosted.wait { CalendarProbe.sheetCanApply != nil })
                #expect(CalendarProbe.sheetCanApply == false)
                #expect(CalendarProbe.sheetShowsOrderProblem)
                hosted.close()
            }
        }
    }
#endif
