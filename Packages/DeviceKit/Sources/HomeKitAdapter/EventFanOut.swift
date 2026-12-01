// EventFanOut — the `DeviceBackend.events` multi-subscriber contract for `HomeKitAdapter` (the same shape as
// SimulatedBackend's `Subscribers`, which is internal to that target).

#if canImport(HomeKit)
    import DeviceKit
    import Foundation
    import os

    /// Thread-safe fan-out: each `makeStream()` returns a fresh stream that receives every event emitted from
    /// then on. `events` is `nonisolated` on the actor, so the registry lives outside actor isolation behind an
    /// `OSAllocatedUnfairLock`.
    final class EventFanOut<Element: Sendable>: Sendable {
        private let continuations = OSAllocatedUnfairLock(initialState: [UUID: AsyncStream<Element>.Continuation]())

        func makeStream() -> AsyncStream<Element> {
            let subscriberID = UUID()
            return AsyncStream(bufferingPolicy: .unbounded) { continuation in
                continuations.withLock { $0[subscriberID] = continuation }
                continuation.onTermination = { [continuations] _ in
                    continuations.withLock { _ = $0.removeValue(forKey: subscriberID) }
                }
            }
        }

        func emit(_ event: Element) {
            continuations.withLock { subscribers in
                for continuation in subscribers.values {
                    continuation.yield(event)
                }
            }
        }
    }
#endif
