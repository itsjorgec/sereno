// TableFilterDateBoundTests — "before", "after" and "between" on a date column (2026-11-06): a bare date is the
// user's local day, a full timestamp an instant (unchanged). Pure tests with fixed zones; SQL parity in this
// process's zone (run under `TZ=Pacific/Auckland` and `TZ=America/Chicago`); the Filter editor's typed forms; the
// chips; and the Device events query, which must still seek the device-log index.

import FlowEngine
@_spi(Testing) import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Date bounds in memory, in SQL and in the Filter editor")
struct TableFilterDateBoundTests {
    private static let chicago = TimeZone(identifier: "America/Chicago") ?? .gmt
    private static let auckland = TimeZone(identifier: "Pacific/Auckland") ?? .gmt
    private static let american = Locale(identifier: "en_US")
    private static let german = Locale(identifier: "de_DE")
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func matches(
        _ op: RowFilter.Operator, _ value: String, _ second: String = "", cell: String, in zone: TimeZone
    ) -> Bool {
        TableFilterMatcher.matches(
            RowFilter(column: "at", op: op, value: value, secondValue: second), type: .datetime,
            value: .date(StoreTimestamp.date(from: cell)), now: now, timeZone: zone
        )
    }

    // MARK: Pure, fixed zones

    @Test("Chicago evening: 19:00 on 6 Nov is 6 Nov, though UTC says 7 Nov")
    func chicagoEvening() {
        let evening = "2026-11-07T01:00:00.000Z"
        #expect(Self.matches(.before, "2026-11-07", cell: evening, in: Self.chicago), "before 7 Nov (was: not)")
        #expect(!Self.matches(.before, "2026-11-06", cell: evening, in: Self.chicago))
        #expect(Self.matches(.after, "2026-11-05", cell: evening, in: Self.chicago))
        #expect(!Self.matches(.after, "2026-11-06", cell: evening, in: Self.chicago), "6 Nov is not after 6 Nov")
        #expect(Self.matches(.between, "2026-11-01", "2026-11-06", cell: evening, in: Self.chicago), "(was: not)")
        #expect(Self.matches(.between, "2026-11-06", "2026-11-06", cell: evening, in: Self.chicago))
        #expect(!Self.matches(.between, "2026-11-07", "2026-11-08", cell: evening, in: Self.chicago))
        // The same instant in UTC terms is 7 Nov.
        #expect(!Self.matches(.before, "2026-11-07", cell: evening, in: .gmt))
    }

    @Test("Chicago falls back (1 Nov 2026, 25 hours): the day runs 05:00Z to 06:00Z the next morning")
    func fallBack() {
        let zone = Self.chicago
        #expect(!Self.matches(.after, "2026-10-31", cell: "2026-11-01T04:59:00.000Z", in: zone))
        #expect(Self.matches(.after, "2026-10-31", cell: "2026-11-01T05:00:00.000Z", in: zone))
        #expect(Self.matches(.between, "2026-11-01", "2026-11-01", cell: "2026-11-02T05:59:00.000Z", in: zone))
        #expect(!Self.matches(.between, "2026-11-01", "2026-11-01", cell: "2026-11-02T06:00:00.000Z", in: zone))
        #expect(Self.matches(.before, "2026-11-02", cell: "2026-11-02T05:59:00.000Z", in: zone))
        #expect(!Self.matches(.before, "2026-11-02", cell: "2026-11-02T06:00:00.000Z", in: zone))
    }

    @Test("Chicago springs forward (8 Mar 2026, 23 hours): the day runs 06:00Z to 05:00Z the next morning")
    func springForward() {
        let zone = Self.chicago
        #expect(Self.matches(.before, "2026-03-09", cell: "2026-03-09T04:59:00.000Z", in: zone))
        #expect(!Self.matches(.before, "2026-03-09", cell: "2026-03-09T05:00:00.000Z", in: zone))
        #expect(!Self.matches(.between, "2026-03-08", "2026-03-08", cell: "2026-03-08T05:59:00.000Z", in: zone))
        #expect(Self.matches(.between, "2026-03-08", "2026-03-08", cell: "2026-03-08T06:00:00.000Z", in: zone))
    }

    @Test("Auckland: 00:30 on 7 Nov local is 11:30Z on 6 Nov")
    func auckland() {
        let cell = "2026-11-06T11:30:00.000Z"
        #expect(Self.matches(.after, "2026-11-06", cell: cell, in: Self.auckland))
        #expect(!Self.matches(.between, "2026-11-01", "2026-11-06", cell: cell, in: Self.auckland))
        #expect(!Self.matches(.before, "2026-11-07", cell: cell, in: Self.auckland))
        #expect(Self.matches(.before, "2026-11-07", cell: cell, in: .gmt))
    }

    @Test("between an instant and the day it falls on: the day stays whole on its side, in the order typed")
    func mixedBetween() {
        // Chicago, 6 Nov: the local day runs 06:00Z on 6 Nov to 06:00Z on 7 Nov; 16:00Z is 10:00 there.
        let zone = Self.chicago
        let cut = "2026-11-06T16:00:00Z"
        // Instant first: 10:00 to the end of the day (review F finding 13; it was the start of the day to 10:00).
        #expect(Self.matches(.between, cut, "2026-11-06", cell: "2026-11-07T05:59:00.000Z", in: zone))
        #expect(!Self.matches(.between, cut, "2026-11-06", cell: "2026-11-06T15:59:00.000Z", in: zone))
        // Day first: the start of the day to 10:00.
        #expect(Self.matches(.between, "2026-11-06", cut, cell: "2026-11-06T06:00:00.000Z", in: zone))
        #expect(!Self.matches(.between, "2026-11-06", cut, cell: "2026-11-06T16:01:00.000Z", in: zone))
        // Ends wholly the wrong way round still swap.
        #expect(Self.matches(.between, "2026-11-08", cut, cell: "2026-11-08T12:00:00.000Z", in: zone))
        #expect(Self.matches(.between, cut, "2026-11-04", cell: "2026-11-05T12:00:00.000Z", in: zone))
        #expect(!Self.matches(.between, cut, "2026-11-04", cell: "2026-11-06T17:00:00.000Z", in: zone))
        // In Auckland 16:00Z on 6 Nov is 05:00 on 7 Nov: wholly after 6 Nov, so the ends swap there.
        #expect(Self.matches(.between, cut, "2026-11-06", cell: "2026-11-06T00:00:00.000Z", in: Self.auckland))
    }

    @Test("a timestamp is an instant in every zone, as before")
    func instantsUnchanged() {
        let cell = "2026-11-06T18:00:00.000Z"
        for zone in [Self.chicago, Self.auckland, .gmt] {
            #expect(!Self.matches(.before, "2026-11-06T18:00:00Z", cell: cell, in: zone))
            #expect(Self.matches(.before, "2026-11-06T18:00:00.001Z", cell: cell, in: zone))
            #expect(Self.matches(.after, "2026-11-06T11:59:59-06:00", cell: cell, in: zone))
            #expect(Self.matches(.between, "2026-11-06T18:00:00Z", "2026-11-06T17:00:00Z", cell: cell, in: zone))
            #expect(!Self.matches(.between, "2026-11-06T10:00:00Z", "2026-11-06T17:59:59Z", cell: cell, in: zone))
            #expect(!Self.matches(.before, "2026-11-06T18:00:00", cell: cell, in: zone), "no zone: unreadable")
        }
    }

    // MARK: SQL parity, this process's zone

    /// One row every 2 h 10 min from 25 Oct to 5 Nov 2026 (across Chicago's change and around every midnight).
    private static let stamps: [String] = {
        let start = StoreTimestamp.date(from: "2026-10-25T00:00:00.000Z") ?? now
        return (0 ..< 122).map { StoreTimestamp.string(from: start.addingTimeInterval(Double($0) * 130 * 60)) }
    }()

    private static let column = [TableFilterColumn(id: "at", title: "at", type: .datetime)]

    @Test("SQL and memory pick the same rows for bare dates and for timestamps")
    func parity() async throws {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("bounds", columns: [DeclaredColumn(name: "at", type: .datetime)])
        var ids: [Int64] = []
        for stamp in Self.stamps {
            try await ids.append(tables.insert(["at": .string(stamp)], into: "bounds"))
        }
        let values = [
            ("2026-11-01", "2026-11-03"), ("2026-11-03", "2026-10-31"), ("2026-10-26", "2026-10-26"),
            ("2026-11-01T05:00:00Z", "2026-11-02T06:00:00Z"), ("2026-11-02T00:00:00-06:00", "2026-10-30T12:00:00Z"),
            ("2026-10-31", "2026-11-02T06:00:00Z"),
        ]
        var checked = 0
        for (value, second) in values {
            for op in [RowFilter.Operator.before, .after, .between] {
                let filter = RowFilter(column: "at", op: op, value: value, secondValue: second)
                let sql = try await Set(tables.rows(
                    in: "bounds", query: RowQuery(filters: [filter]), page: PageRequest(limit: 500), now: Self.now
                ).rows.map(\.id))
                let memory = Set(zip(Self.stamps, ids).filter { stamp, _ in
                    TableFilterMatcher.matchesAll([filter], columns: Self.column, now: Self.now) { _ in
                        .date(StoreTimestamp.date(from: stamp))
                    }
                }.map(\.1))
                #expect(sql == memory, "\(op.label) \(value) \(second) in \(TimeZone.current.identifier)")
                #expect(!sql.isEmpty || op == .before, "\(op.label) \(value)")
                checked += 1
            }
        }
        #expect(checked == 18)
    }

    @Test("Device events: before a bare date still seeks the device-log index for a device's history")
    func deviceEventsPlan() async throws {
        let database = try AppDatabase.inMemory()
        let log = DeviceLogRepository(database: database)
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        try await log.append((0 ..< 400).map { index in
            DeviceLogEntry(
                deviceID: "device-\(index % 4)", capability: "cap-\(index % 3)", value: .bool(true), previous: nil,
                kind: .state, observedAt: anchor.addingTimeInterval(Double(index) * 600)
            )
        })
        let request = DataOpenRequest.deviceHistory(
            deviceID: "device-1", deviceName: "Lamp", capability: "cap-1", capabilityName: "Cap 1"
        )
        let filters = request.filters.map(\.filter) + [
            RowFilter(column: "observed_at", op: .between, value: "2027-01-15", secondValue: "2027-01-16"),
        ]
        let columns = BuiltInTable.columns(of: request.table)
        let page = try BuiltInTable.pageSQL(
            view: request.table, columns: columns, query: RowQuery(filters: filters),
            page: PageRequest(offset: 0, limit: 100), now: anchor
        )
        #expect(page.sql.contains("observed_at >= ?") && page.sql.contains("date(observed_at, 'localtime') >= ?"))
        let plan = try await database.userTables.queryPlan(sql: page.sql, arguments: page.arguments)
        let index = "idx_device_state_log_device_kind_capability_observed_at"
        #expect(plan.contains { step in
            step.hasPrefix("SEARCH") && step.contains(index) && step.contains("capability=?")
                && step.contains("observed_at>")
        }, "plan: \(plan)")
        let rows = try await database.userTables.query(sql: page.sql, arguments: page.arguments, limit: 100)
        let expected = (0 ..< 400).filter { $0 % 12 == 1 }.filter { index in
            let day = RowListSQL.dayKey(of: anchor.addingTimeInterval(Double(index) * 600))
            return day >= "2027-01-15" && day <= "2027-01-16"
        }
        #expect(!expected.isEmpty)
        #expect(rows.rows.count == expected.count)
    }

    // MARK: The Filter editor

    @Test("the editor reads a day in the header menu's forms, keeps a timestamp, refuses the rest with its message")
    func editorForms() {
        func staged(_ op: RowFilter.Operator, _ value: String, _ second: String = "", in locale: Locale) -> RowFilter {
            TableFilterEditor.boundFilter(
                RowFilter(column: "at", op: op, value: value, secondValue: second), locale: locale
            )
        }
        #expect(staged(.before, "11/6/2026", in: Self.american).value == "2026-11-06")
        #expect(staged(.after, "6.11.2026", in: Self.german).value == "2026-11-06")
        let between = staged(.between, "2026-11-1", "11/6/26", in: Self.american)
        #expect(between.value == "2026-11-01" && between.secondValue == "2026-11-06")
        #expect(staged(.before, " 2026-11-06T18:00:00Z ", in: Self.american).value == "2026-11-06T18:00:00Z")
        #expect(staged(.after, "2026-11-06T12:00:00-06:00", in: Self.american).value == "2026-11-06T12:00:00-06:00")
        #expect(staged(.after, "yesterday", in: Self.american).value == "yesterday", "kept, and refused")

        func problem(_ op: RowFilter.Operator, _ value: String, _ second: String = "") -> String? {
            TableFilterEditor.boundProblem(
                RowFilter(column: "at", op: op, value: value, secondValue: second), locale: Self.american
            )
        }
        #expect(problem(.before, "11/6/2026") == nil)
        #expect(problem(.before, "2026-11-06T18:00:00Z") == nil)
        #expect(problem(.before, "yesterday") == TableDayInput.message(for: "yesterday", locale: Self.american))
        #expect(problem(.after, "2026-02-30") == TableDayInput.message(for: "2026-02-30", locale: Self.american))
        #expect(problem(.after, "2026-11-06T18:00:00") != nil, "a timestamp without a zone is not read")
        #expect(problem(.between, "2026-11-01", "13/6/2026") == TableDayInput.message(
            for: "13/6/2026", locale: Self.american
        ))
        #expect(problem(.between, "2026-11-01", "") == "", "an empty field holds Apply without a message")
        #expect(TableDayInput.takesBounds(.between, type: .datetime) && !TableDayInput.takesBounds(
            .between,
            type: .number
        ))
    }

    // MARK: Chips

    @Test("chips: bare dates read as days, timestamps as written")
    func chips() {
        let label = TableFilterChipLabel(column: "Time", isIdentifier: false, type: .datetime)
        let short = { (key: String) in TableValueLabel.short(key, type: .datetime) }
        let before = RowFilter(column: "time", op: .before, value: "2026-11-06")
        #expect(label.valueText(for: before) == short("2026-11-06"))
        let after = RowFilter(column: "time", op: .after, value: "2026-11-06")
        #expect(label.valueText(for: after) == short("2026-11-06"))
        let between = RowFilter(column: "time", op: .between, value: "2026-11-06", secondValue: "2026-11-01")
        #expect(label.valueText(for: between) == "\(short("2026-11-01")) and \(short("2026-11-06"))")
        #expect(label.spokenValue(for: between) == label.valueText(for: between))
        let stamp = RowFilter(column: "time", op: .before, value: "2026-11-06T18:00:00Z")
        #expect(label.valueText(for: stamp) == "2026-11-06T18:00:00Z")
        let mixed = RowFilter(column: "time", op: .between, value: "2026-11-01", secondValue: "2026-11-06T18:00:00Z")
        #expect(label.valueText(for: mixed) == "2026-11-01 – 2026-11-06T18:00:00Z")
        let number = TableFilterChipLabel(column: "Rows", isIdentifier: false, type: .number)
        #expect(number.valueText(for: RowFilter(column: "rows", op: .between, value: "1", secondValue: "4")) == "1 – 4")
        #expect(short("2026-11-06").contains("6") && !short("2026-11-06").contains("2026-"))
    }
}
