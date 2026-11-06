// DataValueListCancelTests — a header menu's value read that is cancelled (the user typed another character, or the
// menu closed) is not a failure: `DataModel.valueList` answers quietly, never with "Could not list this column's
// values.", for a user table and for Device events. The cancellation is a real one: GRDB sees the cancelled task and
// throws `CancellationError` (FlowStore's `ReviewFValueListTests` shows the same for a read interrupted mid-statement).

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Cancelled value-list reads (D-106)", .timeLimit(.minutes(1)))
@MainActor
struct DataValueListCancelTests {
    private func makeModel(open table: String) async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        try await DataPreview.seedDeviceLog(database, now: Date())
        let model = try DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: UITest.defaults()
        )
        await model.start()
        await model.open(table)
        return model
    }

    /// The model's answer to `query` from a task cancelled before the read starts.
    private func cancelledAnswer(_ model: DataModel, _ query: TableValueQuery) async -> TableValueList {
        let task = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.valueList(query)
        }
        return await task.value
    }

    @Test("a cancelled read of a user table's values shows no failure line")
    func userTable() async throws {
        let model = try await makeModel(open: "readings")
        let cancelled = await cancelledAnswer(model, TableValueQuery(column: "room"))
        #expect(cancelled.failure == nil, "a cancelled read is not a failure")
        #expect(cancelled.items.isEmpty)
        let answered = await model.valueList(TableValueQuery(column: "room"))
        #expect(answered.failure == nil && answered.items.count == 4, "the next read answers as before")
    }

    @Test("a cancelled read of Device events' values shows no failure line")
    func deviceEvents() async throws {
        let model = try await makeModel(open: BuiltInTable.deviceEvents)
        let cancelled = await cancelledAnswer(model, TableValueQuery(column: "room"))
        #expect(cancelled.failure == nil, "a cancelled read is not a failure")
        let answered = await model.valueList(TableValueQuery(column: "room"))
        #expect(answered.failure == nil && !answered.items.isEmpty)
    }

    @Test("a read that really fails still says so")
    func realFailure() async throws {
        let model = try await makeModel(open: "readings")
        let failed = await model.valueList(TableValueQuery(column: "no_such_column"))
        #expect(failed.failure == DataModel.valueListFailure)
    }
}
