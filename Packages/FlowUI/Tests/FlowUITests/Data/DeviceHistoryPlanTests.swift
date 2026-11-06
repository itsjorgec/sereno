// DeviceHistoryPlanTests — "View history in Data" must seek the v008 device-log index (D-98). The SQL is built by
// the same code the Data grid runs for the real request, then planned by FlowStore; invented rows only.

@_spi(Testing) import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("View history in Data: query plan")
@MainActor
struct DeviceHistoryPlanTests {
    private static let index = "idx_device_state_log_device_kind_capability_observed_at"

    /// A SEARCH step on the v008 index whose seek covers device, kind and capability (not the device alone).
    private static func seeksAllThree(_ step: String) -> Bool {
        step.hasPrefix("SEARCH") && step.contains(index) && step.contains("device_id=?")
            && step.contains("kind=?") && step.contains("capability=?")
    }

    private func plans() async throws -> (page: [String], count: [String]) {
        let database = try AppDatabase.inMemory()
        let log = DeviceLogRepository(database: database)
        let anchor = Date(timeIntervalSince1970: 1_800_000_000)
        var entries: [DeviceLogEntry] = []
        for index in 0 ..< 4000 {
            let reachability = index % 10 == 9
            entries.append(DeviceLogEntry(
                deviceID: "device-\(index % 20)",
                capability: reachability ? "reachable" : "cap-\(index % 8)",
                value: .bool(true), previous: nil, kind: reachability ? .reachability : .state,
                observedAt: anchor.addingTimeInterval(Double(index))
            ))
        }
        try await log.append(entries)
        let request = DataOpenRequest.deviceHistory(
            deviceID: "device-3", deviceName: "Lamp", capability: "cap-3", capabilityName: "Cap 3"
        )
        let query = RowQuery(filters: request.filters.map(\.filter))
        let columns = BuiltInTable.columns(of: request.table)
        let page = try BuiltInTable.pageSQL(
            view: request.table, columns: columns, query: query, page: PageRequest(offset: 0, limit: 25), now: anchor
        )
        let count = try BuiltInTable.countSQL(view: request.table, columns: columns, query: query, now: anchor)
        let tables = database.userTables
        return try await (
            tables.queryPlan(sql: page.sql, arguments: page.arguments),
            tables.queryPlan(sql: count.sql, arguments: count.arguments)
        )
    }

    @Test("the page query seeks the index on device and capability and needs no sort")
    func pagePlan() async throws {
        let plan = try await plans().page
        print("PAGE PLAN:", plan)
        #expect(plan.contains { Self.seeksAllThree($0) }, "plan: \(plan)")
        #expect(plan.contains { $0.contains("TEMP B-TREE") } == false, "plan: \(plan)")
    }

    @Test("the count query seeks the index on device and capability")
    func countPlan() async throws {
        let plan = try await plans().count
        print("COUNT PLAN:", plan)
        #expect(plan.contains { Self.seeksAllThree($0) }, "plan: \(plan)")
    }

    @Test("the implied state condition is bound, and a log marker as capability adds none")
    func impliedKindOnlyForRealCapabilities() throws {
        let columns = BuiltInTable.deviceEventColumns
        func statement(_ capability: String) throws -> BuiltInTable.Statement {
            try BuiltInTable.whereSQL(
                RowQuery(filters: [RowFilter(column: "capability", op: .equals, value: capability)]),
                columns: columns, now: Date(timeIntervalSince1970: 0)
            )
        }
        let real = try statement("brightness")
        #expect(real.sql.contains("kind = ?") && real.arguments.last == .text("state"))
        #expect(try statement("reachable").sql.contains("kind") == false)
        #expect(try statement("device").sql.contains("kind") == false)
    }
}
