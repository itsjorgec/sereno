// LatestWinsWriter — coalesces the writes of a continuous control (D-96): per key, at most one write in flight; a
// newer value replaces the one waiting (never a queue); consecutive writes start at least `interval` apart; release
// sends the final value unless that exact value was the last one sent.

import Foundation

@MainActor
final class LatestWinsWriter<Key: Hashable & Sendable, Value: Equatable & Sendable> {
    /// Sends one value; returns `false` when the write failed, which drops whatever is waiting for that key.
    typealias Send = @MainActor (Key, Value) async -> Bool

    var send: Send = { _, _ in true }
    private let interval: Duration
    private var waiting: [Key: Value] = [:]
    private var lastSent: [Key: Value] = [:]
    private var pumps: [Key: Task<Void, Never>] = [:]
    private var pumpIDs: [Key: Int] = [:]
    private var nextPumpID = 0

    init(interval: Duration) {
        self.interval = interval
    }

    /// A new value while dragging: replaces the waiting one, or starts sending at once when nothing is in flight.
    func submit(_ value: Value, for key: Key) {
        waiting[key] = value
        guard pumps[key] == nil else { return }
        nextPumpID += 1
        let id = nextPumpID
        pumpIDs[key] = id
        pumps[key] = Task { [weak self] in
            await self?.pump(key, id: id)
        }
    }

    /// The value on release: sent unless it is the last value sent (or in flight) and nothing newer waits.
    func finish(_ value: Value, for key: Key) {
        if lastSent[key] == value {
            waiting[key] = nil
            return
        }
        submit(value, for: key)
    }

    /// A value is waiting behind the write in flight.
    func hasWaiting(_ key: Key) -> Bool {
        waiting[key] != nil
    }

    /// A write is in flight or waiting for `key`.
    func isActive(_ key: Key) -> Bool {
        pumps[key] != nil
    }

    /// Waits until every write for `key` has been sent (tests, `DevicesModel.write`).
    func drain(_ key: Key) async {
        await pumps[key]?.value
    }

    func cancelAll() {
        for pump in pumps.values {
            pump.cancel()
        }
        pumps = [:]
        pumpIDs = [:]
        waiting = [:]
    }

    private func pump(_ key: Key, id: Int) async {
        let clock = ContinuousClock()
        var lastStart: ContinuousClock.Instant?
        while waiting[key] != nil, !Task.isCancelled {
            if let lastStart {
                let remaining = interval - (clock.now - lastStart)
                if remaining > .zero {
                    try? await Task.sleep(for: remaining)
                }
            }
            // Read after the pause: the value may have been replaced while waiting.
            guard !Task.isCancelled, let value = waiting.removeValue(forKey: key) else { break }
            lastStart = clock.now
            lastSent[key] = value
            if await !send(key, value) {
                waiting[key] = nil
                lastSent[key] = nil
                break
            }
        }
        // A pump cancelled by `cancelAll` must not unregister a newer one for the same key.
        if pumpIDs[key] == id {
            pumps[key] = nil
            pumpIDs[key] = nil
        }
    }
}
