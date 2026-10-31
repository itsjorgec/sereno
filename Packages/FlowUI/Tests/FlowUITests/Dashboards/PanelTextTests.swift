// PanelTextTests — the card's words (D-65): title fallback, footer, ticks, truncation, timeout, error location,
// and the D-67 palette order.

@testable import FlowUI
import Foundation
import Testing

@Suite("Panel text")
struct PanelTextTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("a blank title reads Untitled panel")
    func title() {
        #expect(PanelText.title("  ") == "Untitled panel")
        #expect(PanelText.title(" Humidity ") == "Humidity")
        #expect(PanelText.isBlank(" \n"))
        #expect(!PanelText.isBlank("Humidity"))
    }

    @Test("footer: Updated 12 s ago · 240 rows, then minutes, hours, days")
    func footer() {
        #expect(PanelText.footer(updatedAt: t0, now: t0 + 12, rowCount: 240) == "Updated 12 s ago · 240 rows")
        #expect(PanelText.footer(updatedAt: t0, now: t0, rowCount: 1) == "Updated just now · 1 row")
        #expect(PanelText.age(of: t0, now: t0 + 125) == "2 min ago")
        #expect(PanelText.age(of: t0, now: t0 + 7200) == "2 h ago")
        #expect(PanelText.age(of: t0, now: t0 + 3 * 86400) == "3 d ago")
        #expect(PanelText.age(of: t0, now: t0 - 5) == "just now", "a clock step back is not negative")
        #expect(PanelText.rows(2) == "2 rows")
    }

    @Test("the footer ticks each second for a minute, then on whole minutes of age")
    func ticks() {
        #expect(PanelText.nextTick(after: t0 + 10, updatedAt: t0) == t0 + 11)
        #expect(PanelText.nextTick(after: t0 + 60, updatedAt: t0) == t0 + 120)
        #expect(PanelText.nextTick(after: t0 + 150, updatedAt: t0) == t0 + 180)
    }

    @Test("truncation chip and timeout text")
    func chipAndTimeout() {
        #expect(PanelText.truncated(1000).hasPrefix("Truncated at "))
        #expect(PanelText.timedOut(.seconds(2)) == "Took longer than 2 s")
    }

    @Test("an SQLite byte offset becomes a line and column, counting characters")
    func errorLocation() {
        #expect(PanelText.errorLocation(sql: "SELECT * FORM t", offset: 9) == "Line 1, column 10")
        #expect(PanelText.errorLocation(sql: "SELECT *\nFORM t", offset: 9) == "Line 2, column 1")
        #expect(PanelText.errorLocation(sql: "SELECT 'é' FORM", offset: 12) == "Line 1, column 12")
        #expect(PanelText.errorLocation(sql: "SELECT 'é' FORM", offset: 9) == "Line 1, column 9", "mid-character")
        #expect(PanelText.errorLocation(sql: "SELECT", offset: 99) == nil)
    }

    @Test("D-67: six tokens in order, then the cycle repeats at reduced opacity")
    func palette() {
        #expect((0 ..< 6).map { PanelPalette.slot(for: $0).token } == [0, 1, 2, 3, 4, 5])
        #expect(PanelPalette.slot(for: 0).opacity == 1)
        #expect(PanelPalette.slot(for: 6).token == 0)
        #expect(abs(PanelPalette.slot(for: 6).opacity - 0.7) < 1e-9)
        #expect(PanelPalette.slot(for: 30).opacity == PanelPalette.minimumOpacity)
        #expect(PanelPalette.colors(count: 8).count == 8)
    }
}
