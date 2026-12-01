import DeviceKit
import Foundation
import os

/// Thread-safe multi-subscriber registry for `DeviceEvent`s (and, as `Subscribers<[HomeInfo]>`, home lists).
///
/// `DeviceBackend.events` must be `nonisolated` when implemented by an actor (PRD §12 DeviceKit
/// task spec), so it cannot touch `SimulatedBackend`'s actor-isolated storage directly. This type
/// lives outside actor isolation instead, protected by `OSAllocatedUnfairLock` (available macOS 13+,
/// well under this package's macOS 26 floor) rather than `@unchecked Sendable` — the lock guards a
/// plain `[UUID: AsyncStream<DeviceEvent>.Continuation]` and every access goes through `withLock`.
final class Subscribers<Element: Sendable>: Sendable {
    private let continuations = OSAllocatedUnfairLock(initialState: [UUID: AsyncStream<Element>.Continuation]())

    /// A fresh stream for a new subscriber (`DeviceBackend.events` "must support being requested
    /// more than once … each call returns a fresh stream").
    func makeStream() -> AsyncStream<Element> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            continuations.withLock { $0[subscriberID] = continuation }
            continuation.onTermination = { [continuations] _ in
                continuations.withLock { _ = $0.removeValue(forKey: subscriberID) }
            }
        }
    }

    /// Yields `event` to every currently-registered subscriber.
    func emit(_ event: Element) {
        continuations.withLock { subscribers in
            for continuation in subscribers.values {
                continuation.yield(event)
            }
        }
    }

    /// Finishes every subscriber stream (used when the backend itself is torn down).
    func finishAll() {
        continuations.withLock { subscribers in
            for continuation in subscribers.values {
                continuation.finish()
            }
            subscribers.removeAll()
        }
    }
}
