// LatestWinsWriter — coalesces the writes of a continuous control (D-96): per key, at most one write in flight; a
// newer value replaces the one waiting (never a queue); consecutive writes start at least `interval` apart; release
// sends the final value unless that exact value was already sent in the same gesture.

import Foundation

@MainActor
final class LatestWinsWriter<Key: Hashable & Sendable, Value: Equatable & Sendable> {
    /// Sends one value; returns `false` when the write failed, which drops whatever is waiting for that key.
    typealias Send = @MainActor (Key, Value) async -> Bool
    /// Every write for the key went out and the last one (`Value`) succeeded. Never called after `cancelAll`.
    typealias Drained = @MainActor (Key, Value) -> Void
    /// Waits out the rest of the interval; ends early when the pump is cancelled.
    typealias Sleep = @MainActor (Duration) async -> Void

    var send: Send = { _, _ in true }
    var drained: Drained = { _, _ in }
    private let interval: Duration
    private let sleep: Sleep
    private var waiting: [Key: Value] = [:]
    /// The last value sent in the current gesture: from the first `submit` after a `finish` (or `cancelAll`) to the
    /// next `finish`. Only `finish` reads it, so a value sent in an earlier gesture can never swallow a release.
    private var lastSent: [Key: Value] = [:]
    private var openGestures: Set<Key> = []
    private var pumps: [Key: Task<Void, Never>] = [:]
    private var pumpIDs: [Key: Int] = [:]
    private var nextPumpID = 0

    /// `sleep` is a test seam: tests gate it to observe the interval without wall-clock timing.
    init(interval: Duration, sleep: @escaping Sleep = { try? await Task.sleep(for: $0) }) {
        self.interval = interval
        self.sleep = sleep
    }

    /// A new value while dragging: replaces the waiting one, or starts sending at once when nothing is in flight.
    func submit(_ value: Value, for key: Key) {
        if openGestures.insert(key).inserted {
            lastSent[key] = nil
        }
        enqueue(value, for: key)
    }

    /// The value on release, closing the gesture. Sent unless it is the last value this gesture sent (or has in
    /// flight); returns whether it was queued.
    @discardableResult
    func finish(_ value: Value, for key: Key) -> Bool {
        let alreadySent = openGestures.contains(key) && lastSent[key] == value
        openGestures.remove(key)
        lastSent[key] = nil
        if alreadySent {
            waiting[key] = nil
            return false
        }
        enqueue(value, for: key)
        return true
    }

    /// A write is in flight or waiting for `key`.
    func isActive(_ key: Key) -> Bool {
        pumps[key] != nil
    }

    /// Any write is in flight or waiting (tests).
    var hasActivePumps: Bool {
        !pumps.isEmpty
    }

    /// Waits until every write for `key` has been sent (`DevicesModel.write`).
    func drain(_ key: Key) async {
        await pumps[key]?.value
    }

    /// Stops every pump; values still waiting are dropped and `drained` is not called.
    func cancelAll() {
        for pump in pumps.values {
            pump.cancel()
        }
        pumps = [:]
        pumpIDs = [:]
        waiting = [:]
        lastSent = [:]
        openGestures = []
    }

    private func enqueue(_ value: Value, for key: Key) {
        waiting[key] = value
        guard pumps[key] == nil else { return }
        nextPumpID += 1
        let id = nextPumpID
        pumpIDs[key] = id
        pumps[key] = Task { [weak self] in
            await self?.pump(key, id: id)
        }
    }

    private func pump(_ key: Key, id: Int) async {
        let clock = ContinuousClock()
        var lastStart: ContinuousClock.Instant?
        var lastSuccess: Value?
        while waiting[key] != nil, !Task.isCancelled {
            if let lastStart {
                let remaining = interval - (clock.now - lastStart)
                if remaining > .zero {
                    await sleep(remaining)
                }
            }
            // Read after the pause: the value may have been replaced while waiting.
            guard !Task.isCancelled, let value = waiting.removeValue(forKey: key) else { break }
            lastStart = clock.now
            if openGestures.contains(key) {
                lastSent[key] = value
            }
            if await send(key, value) {
                lastSuccess = value
            } else {
                waiting[key] = nil
                lastSent[key] = nil
                lastSuccess = nil
                break
            }
        }
        // A pump cancelled by `cancelAll` must not unregister a newer one for the same key, nor report.
        guard pumpIDs[key] == id, !Task.isCancelled else { return }
        pumps[key] = nil
        pumpIDs[key] = nil
        if let lastSuccess {
            drained(key, lastSuccess)
        }
    }
}
