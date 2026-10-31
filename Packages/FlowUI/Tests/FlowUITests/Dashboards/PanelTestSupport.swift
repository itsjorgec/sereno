// PanelTestSupport — a manual clock and a scripted panel query for the runner tests.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Synchronization

/// A `Clock` that only moves when a test calls ``advance(by:)``.
final class PanelTestClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant {
            Instant(offset: offset + duration)
        }

        func duration(to other: Instant) -> Duration {
            other.offset - offset
        }

        static func < (lhs: Instant, rhs: Instant) -> Bool {
            lhs.offset < rhs.offset
        }
    }

    private struct Sleeper {
        let id: Int
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [Sleeper] = []
        var cancelled: Set<Int> = []
        var nextID = 0
    }

    private let state = Mutex(State())

    var now: Instant {
        state.withLock { $0.now }
    }

    var minimumResolution: Duration {
        .zero
    }

    /// Tasks currently sleeping on this clock.
    var sleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    func sleep(until deadline: Instant, tolerance _: Duration?) async throws {
        let id = state.withLock { state in
            state.nextID += 1
            return state.nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome: Result<Void, any Error>? = state.withLock { state in
                    if state.cancelled.remove(id) != nil {
                        return .failure(CancellationError())
                    }
                    if deadline <= state.now {
                        return .success(())
                    }
                    state.sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                    return nil
                }
                if let outcome {
                    continuation.resume(with: outcome)
                }
            }
        } onCancel: {
            let sleeper: Sleeper? = state.withLock { state in
                guard let index = state.sleepers.firstIndex(where: { $0.id == id }) else {
                    state.cancelled.insert(id)
                    return nil
                }
                return state.sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        let due: [Sleeper] = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.deadline <= now }
            state.sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }
}

/// A panel query that records calls, can hold them until released, and answers per SQL.
actor PanelScriptedQuery {
    private(set) var calls: [String] = []
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0
    private var holding = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var answers: [String: Result<QueryResult, QueryError>] = [:]

    func answer(_ sql: String, with result: Result<QueryResult, QueryError>) {
        answers[sql] = result
    }

    func hold() {
        holding = true
    }

    func release() {
        holding = false
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }

    func count(_ sql: String) -> Int {
        calls.count { $0 == sql }
    }

    func run(_ panel: Panel) async throws -> QueryResult {
        calls.append(panel.sql)
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        defer { inFlight -= 1 }
        if holding {
            await withCheckedContinuation { held.append($0) }
        }
        switch answers[panel.sql] {
        case let .success(result): return result
        case let .failure(error): throw error
        case nil: return PanelScriptedQuery.result(tables: [])
        }
    }

    static func result(tables: Set<String>, rows: [[JSONValue]] = [[1]]) -> QueryResult {
        QueryResult(
            columns: [QueryResult.Column(name: "v", type: .number)], rows: rows, isTruncated: false,
            duration: .zero, tablesRead: tables
        )
    }
}
