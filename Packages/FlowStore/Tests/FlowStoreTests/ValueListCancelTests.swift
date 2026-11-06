// ValueListCancelTests — a value-list read cancelled while SQLite is stepping (the header menu asked again) surfaces
// as `CancellationError`, not as a `DatabaseError` with `SQLITE_INTERRUPT`: FlowUI's `DataModel.valueList` relies on
// that to answer quietly instead of showing its failure line.

@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Value lists: a cancelled read", .timeLimit(.minutes(1)))
struct ValueListCancelTests {
    @Test("distinctValues interrupted mid-statement throws CancellationError")
    func midStatement() async throws {
        let database = try AppDatabase.inMemory()
        let tables = database.userTables
        try await tables.createTable("nums", columns: [DeclaredColumn(name: "n", type: .number)])
        for number in 0 ..< 50 {
            try await tables.insert(["n": .number(Double(number))], into: "nums")
        }
        let (started, signal) = AsyncStream<Void>.makeStream()
        let release = DispatchSemaphore(value: 0)
        // The number column's key function, replaced on the one in-memory connection by a gate: its first call
        // reports that SQLite is stepping, then holds the statement until the test has cancelled the read.
        try await database.write { db in
            db.add(function: DatabaseFunction(RowListSQL.Functions.numberKey, argumentCount: 1, pure: false) { values in
                signal.yield()
                _ = release.wait(timeout: .now() + 5)
                return Int64.fromDatabaseValue(values[0]).map(RowListSQL.integerKey)
            })
        }
        let read = Task { try await tables.distinctValues(in: "nums", column: "n") }
        var iterator = started.makeAsyncIterator()
        #expect(await iterator.next() != nil, "the statement never started")
        read.cancel()
        // Let every gated call through: the interrupt GRDB set on cancellation stops the statement at its next step.
        for _ in 0 ..< 60 {
            release.signal()
        }
        do {
            let list = try await read.value
            Issue.record("the cancelled read finished with \(list.values.count) values")
        } catch {
            #expect(error is CancellationError, "a cancelled read must throw CancellationError, not \(error)")
        }
    }
}
