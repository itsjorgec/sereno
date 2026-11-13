// TimeRangeTests — the pure rules of the dashboard time range (D-119): preset and custom ranges on an injected
// clock, `:bucket_seconds` at every boundary, the picker's rows and titles, the "No time range" marker and the
// editor's insert.

import FlowEngine
import FlowFormat
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboard time range")
struct TimeRangeTests {
    /// 2026-09-30T18:00:00Z.
    static let now = Date(timeIntervalSince1970: 1_790_791_200)
    static let utc = TimeZone(identifier: "UTC") ?? .gmt
    static let english = Locale(identifier: "en_US")

    // MARK: Ranges

    @Test("a preset ends now and reaches back its span; it moves with the clock", arguments: [
        (DashboardTimeRange.Preset.last15Minutes, 900.0, 60), (.last30Minutes, 1800, 60), (.lastHour, 3600, 60),
        (.last24Hours, 86400, 300), (.last7Days, 604_800, 1800), (.last30Days, 2_592_000, 3600),
        (.last60Days, 5_184_000, 10800), (.last90Days, 7_776_000, 10800),
    ])
    func preset(preset: DashboardTimeRange.Preset, span: TimeInterval, bucket: Int) {
        let range = DashboardTimeRange.preset(preset)
        let (from, to) = range.interval(now: Self.now)
        #expect(to == Self.now)
        #expect(from == Self.now.addingTimeInterval(-span))
        #expect(range.parameters(now: Self.now) == PanelQueryParameters(from: from, to: to, bucketSeconds: bucket))
        let later = Self.now.addingTimeInterval(600)
        #expect(range.interval(now: later) == (later.addingTimeInterval(-span), later))
    }

    @Test("a custom range is fixed whatever the clock says")
    func custom() throws {
        let from = Self.now.addingTimeInterval(-3 * 86400)
        let range = try #require(DashboardTimeRange.custom(between: from, and: Self.now))
        #expect(range.interval(now: Self.now.addingTimeInterval(86400)) == (from, Self.now))
        #expect(range.parameters(now: .distantFuture).bucketSeconds == 1800)
    }

    @Test("the bucket rule at every boundary: a limit belongs to the smaller bucket", arguments: [
        (0, 60), (60, 60), (3600, 60), (3601, 300), (86400, 300), (86401, 1800), (604_800, 1800),
        (604_801, 3600), (2_592_000, 3600), (2_592_001, 10800), (7_776_000, 10800), (7_776_001, 21600),
        (31_536_000, 21600),
    ] as [(TimeInterval, Int)])
    func bucket(span: TimeInterval, seconds: Int) {
        #expect(TimeBucket.seconds(forSpan: span) == seconds)
    }

    @Test("the presets' points per series: the rule aims at 500; 30 d and 90 d, at a limit, reach 720")
    func bucketPoints() {
        let points = DashboardTimeRange.Preset.allCases.map {
            Int($0.seconds) / TimeBucket.seconds(forSpan: $0.seconds)
        }
        #expect(points == [15, 30, 60, 288, 336, 720, 480, 720])
    }

    // MARK: Picker

    @Test("the picker lists the presets in D-119 order; a custom range adds its own checked row")
    func pickerRows() throws {
        let presets = TimeRangePicker.items(for: .defaultRange)
        #expect(presets.map(\.title) == [
            "Last 15 min", "Last 30 min", "Last 1 h", "Last 24 h", "Last 7 d", "Last 30 d", "Last 60 d", "Last 90 d",
        ])
        #expect(TimeRangePicker.choice(for: .defaultRange) == .preset(.last24Hours))
        #expect(TimeRangePicker.customTitle == "Custom…")
        let custom = try #require(DashboardTimeRange.custom(between: Self.now.addingTimeInterval(-3600), and: Self.now))
        let rows = TimeRangePicker.items(for: custom, locale: Self.english, timeZone: Self.utc)
        #expect(rows.count == 9)
        #expect(rows.last?.value == .custom)
        #expect(TimeRangePicker.choice(for: custom) == .custom)
        #expect(rows.last?.title == custom.title(locale: Self.english, timeZone: Self.utc))
        #expect(custom.title(locale: Self.english, timeZone: Self.utc).contains("5:00"))
        #expect(custom.title(locale: Self.english, timeZone: Self.utc).contains(" – "))
    }

    @Test("Custom… applies only when From is before To")
    func customGate() {
        #expect(CustomRangeSheet.range(from: Self.now, to: Self.now.addingTimeInterval(60)) != nil)
        #expect(CustomRangeSheet.range(from: Self.now, to: Self.now) == nil)
        #expect(CustomRangeSheet.range(from: Self.now, to: Self.now.addingTimeInterval(-60)) == nil)
    }

    // MARK: Marker

    @Test("the marker shows over a result whose statement names neither :from nor :to, never without a result")
    func marker() {
        func result(_ names: Set<String>) -> QueryResult {
            QueryResult(columns: [], rows: [], isTruncated: false, duration: .zero, parameterNames: names)
        }
        #expect(!TimeRangeMarker.shows(for: nil))
        #expect(TimeRangeMarker.shows(for: result([])))
        #expect(TimeRangeMarker.shows(for: result([":bucket_seconds"])))
        #expect(!TimeRangeMarker.shows(for: result([":from"])))
        #expect(!TimeRangeMarker.shows(for: result([":to"])))
        #expect(!TimeRangeMarker.shows(for: result([":from", ":to", ":bucket_seconds"])))
        #expect(TimeRangeMarker.text == "No time range")
    }

    // MARK: Insert

    @Test("insert at a caret in the middle pads with spaces and puts the caret after the clause")
    func insertMiddle() {
        let sql = "SELECT * FROM t WHERE  ORDER BY 1"
        let caret = ("SELECT * FROM t WHERE " as NSString).length
        let (text, after) = TimeRangeInsert.insert(column: "observed_at", into: sql, at: caret)
        #expect(text == "SELECT * FROM t WHERE observed_at BETWEEN :from AND :to ORDER BY 1")
        #expect(after == caret + "observed_at BETWEEN :from AND :to".utf16.count)
        let tight = TimeRangeInsert.insert(column: "at", into: "WHEREx", at: 5)
        #expect(tight.sql == "WHERE at BETWEEN :from AND :to x")
        #expect(tight.caret == 5 + " at BETWEEN :from AND :to".utf16.count)
    }

    @Test("insert at the end, with no caret, and with a caret past the end all append")
    func insertEnd() {
        let sql = "SELECT * FROM t WHERE"
        let expected = "SELECT * FROM t WHERE recorded_at BETWEEN :from AND :to"
        #expect(TimeRangeInsert.insert(column: "recorded_at", into: sql, at: (sql as NSString).length).sql == expected)
        #expect(TimeRangeInsert.insert(column: "recorded_at", into: sql, at: nil).sql == expected)
        #expect(TimeRangeInsert.insert(column: "recorded_at", into: sql, at: 999).sql == expected)
        #expect(TimeRangeInsert.insert(column: "recorded_at", into: "", at: nil).sql
            == "recorded_at BETWEEN :from AND :to")
        #expect(TimeRangeInsert.insert(column: "x", into: "é WHERE", at: nil)
            .caret == ("é WHERE x BETWEEN :from AND :to" as NSString).length)
    }

    @Test("a SQL that already names :from disables the button; odd names are quoted")
    func insertGuards() {
        #expect(!TimeRangeInsert.canInsert(into: "SELECT 1 WHERE t > :from"))
        #expect(TimeRangeInsert.canInsert(into: "SELECT 1 WHERE t < :to"))
        #expect(TimeRangeInsert.clause(column: " observed_at ") == "observed_at BETWEEN :from AND :to")
        #expect(TimeRangeInsert.clause(column: "my col") == "\"my col\" BETWEEN :from AND :to")
        #expect(TimeRangeInsert.clause(column: "a\"b") == "\"a\"\"b\" BETWEEN :from AND :to")
        #expect(TimeRangeInsert.clause(column: "1st") == "\"1st\" BETWEEN :from AND :to")
    }

    @Test("the column menu lists timestamp-looking columns first; the default falls back to recorded_at")
    func columns() {
        let columns: [QueryResult.Column] = [
            .init(name: "room", type: .text), .init(name: "hour", type: .datetime), .init(name: "value", type: .number),
            .init(name: "updated_at", type: .text),
        ]
        #expect(TimeRangeInsert.columnChoices(columns) == ["hour", "updated_at", "room", "value"])
        #expect(TimeRangeInsert.defaultColumn(columns) == "hour")
        #expect(TimeRangeInsert.defaultColumn([.init(name: "n", type: .number)]) == "recorded_at")
        #expect(TimeRangeInsert.defaultColumn([]) == "recorded_at")
    }
}
