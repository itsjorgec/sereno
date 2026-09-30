// RuntimeEventBus — fans ``RuntimeEvent``s out to every live `AsyncStream` subscriber (ADR 0027 §3): the
// runs drawer, the sidebar status dots and the health pill all follow the runtime through it.

import Foundation
import Synchronization

/// A multi-subscriber broadcast of runtime events. Events are delivered in the order the observing store
/// reports them; a subscriber that falls behind keeps every event (unbounded buffer — the UI drains on the
/// main actor within a frame, and the runner produces a handful of events per run). A `Mutex` guards the
/// subscriber table because the producer is a synchronous `@Sendable` closure on the store's actor (the
/// same precedent as `EventFanOut` in the HomeKit adapter; ADR 0017's rule is about engine code).
public final class RuntimeEventBus: Sendable {
    private let subscribers = Mutex<[UUID: AsyncStream<RuntimeEvent>.Continuation]>([:])

    public init() {}

    /// A stream of every event from now on; ends when the subscriber stops iterating or the bus is finished.
    public func events() -> AsyncStream<RuntimeEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<RuntimeEvent>.makeStream()
        continuation.onTermination = { [weak self] _ in
            self?.subscribers.withLock { _ = $0.removeValue(forKey: id) }
        }
        subscribers.withLock { $0[id] = continuation }
        return stream
    }

    /// Delivers `event` to every subscriber.
    public func publish(_ event: RuntimeEvent) {
        let continuations = subscribers.withLock { Array($0.values) }
        for continuation in continuations {
            continuation.yield(event)
        }
    }

    /// Ends every subscriber's stream (the runtime stopped for good).
    public func finish() {
        let continuations = subscribers.withLock { table in
            let values = Array(table.values)
            table.removeAll()
            return values
        }
        for continuation in continuations {
            continuation.finish()
        }
    }

    /// How many streams are open (tests).
    public var subscriberCount: Int {
        subscribers.withLock { $0.count }
    }
}
