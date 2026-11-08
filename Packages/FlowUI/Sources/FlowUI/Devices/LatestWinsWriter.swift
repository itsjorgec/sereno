// LatestWinsWriter — coalesces the writes of a continuous control (D-96): per key, at most one write in flight; a
// newer value replaces the one waiting (never a queue); writes start at least `interval` apart, also across pumps
// (a pump that starts soon after the last one ended waits out the rest); release sends the final value unless that
// exact value was already sent in the same gesture.

import Foundation

@MainActor
final class LatestWinsWriter<Key: Hashable & Sendable, Value: Equatable & Sendable> {
    /// What one write came to.
    enum Outcome: Sendable, Equatable {
        /// Sent, and the device took the value as asked.
        case sent
        /// Sent, and the backend reports it wrote this value instead (snapped to the device's step or clamped,
        /// ADR 0034 §6): it is what the drained callback verifies against.
        case written(Value)
        /// Failed: the waiting value is dropped (the control returns to the device's value).
        case failed
        /// Failed, but its outcome is no longer shown (the user left it): a value asked for since still goes out.
        case failedUnreported
    }

    /// Sends one value. `reporting` is `false` after `stopReporting` (the section was left): the write must go out
    /// but nothing may show it.
    typealias Send = @MainActor (_ key: Key, _ value: Value, _ reporting: Bool) async -> Outcome
    /// Every write for the key went out and the last one succeeded; `Value` is what it wrote (the value sent, or the
    /// one `.written` reported). Never called for a pump whose key is not reporting.
    typealias Drained = @MainActor (Key, Value) -> Void
    /// Waits out the rest of the interval; ends early when the pump is cancelled.
    typealias Sleep = @MainActor (Duration) async -> Void

    var send: Send = { _, _, _ in .sent }
    var drained: Drained = { _, _ in }
    private let interval: Duration
    private let sleep: Sleep
    private let clock = ContinuousClock()
    private var waiting: [Key: Value] = [:]
    /// The last value sent in the current gesture: from the first `submit` after a `finish` (or `stopReporting`) to
    /// the next `finish`. Only `finish` reads it, so a value sent in an earlier gesture can never swallow a release.
    private var lastSent: [Key: Value] = [:]
    private var openGestures: Set<Key> = []
    /// When each key's last write started, kept after its pump ends so the next pump keeps the interval.
    private var lastStarts: [Key: ContinuousClock.Instant] = [:]
    /// Keys whose writes still go out after `stopReporting` but report nothing; a new `submit`/`finish` reports again.
    private var unreported: Set<Key> = []
    /// Keys whose write is in flight.
    private var sending: Set<Key> = []
    private var pumps: [Key: Task<Void, Never>] = [:]
    private var pumpIDs: [Key: Int] = [:]
    private var nextPumpID = 0

    /// `sleep` is a test seam: tests gate it to observe the interval without wall-clock timing.
    init(interval: Duration, sleep: @escaping Sleep = { try? await Task.sleep(for: $0) }) {
        self.interval = interval
        self.sleep = sleep
    }

    /// A new value while dragging: replaces the waiting one, or starts sending (after the rest of the interval)
    /// when nothing is in flight.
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

    /// A value for `key` waits to be sent.
    func isWaiting(_ key: Key) -> Bool {
        waiting[key] != nil
    }

    /// Any write is in flight or waiting (tests).
    var hasActivePumps: Bool {
        !pumps.isEmpty
    }

    /// Waits until every write for `key` has been sent (`DevicesModel.write`).
    func drain(_ key: Key) async {
        await pumps[key]?.value
    }

    /// The section was left (D-96: the final value is always sent on release). Values of released gestures still
    /// go out, without reporting; the waiting value of a gesture still open is dropped. A write in flight finishes
    /// (it cannot be called back) and reports nothing. Each pump ends by itself once it has nothing left to send;
    /// a pump pausing in the interval with nothing left waiting is cancelled so the pause ends at once.
    func stopReporting() {
        for key in openGestures {
            waiting[key] = nil
        }
        openGestures = []
        lastSent = [:]
        // Pumps still running keep their interval; the rest start afresh.
        lastStarts = lastStarts.filter { pumps[$0.key] != nil }
        for (key, pump) in pumps {
            unreported.insert(key)
            if waiting[key] == nil, !sending.contains(key) {
                pump.cancel()
            }
        }
    }

    private func enqueue(_ value: Value, for key: Key) {
        unreported.remove(key)
        waiting[key] = value
        guard pumps[key] == nil else { return }
        startPump(for: key)
    }

    private func startPump(for key: Key) {
        nextPumpID += 1
        let id = nextPumpID
        pumpIDs[key] = id
        pumps[key] = Task { [weak self] in
            await self?.pump(key, id: id)
        }
    }

    private func pump(_ key: Key, id: Int) async {
        var lastSuccess: Value?
        while waiting[key] != nil, !Task.isCancelled {
            await waitOutInterval(for: key)
            // Read after the pause: the value may have been replaced (or dropped) while waiting.
            guard !Task.isCancelled, let value = waiting.removeValue(forKey: key) else { break }
            lastStarts[key] = clock.now
            if openGestures.contains(key) {
                lastSent[key] = value
            }
            sending.insert(key)
            let outcome = await send(key, value, !unreported.contains(key))
            sending.remove(key)
            switch outcome {
            case .sent: lastSuccess = value
            case let .written(written): lastSuccess = written
            case .failed, .failedUnreported:
                lastSuccess = nil
                lastSent[key] = nil
            }
            if outcome == .failed {
                waiting[key] = nil
            }
        }
        pumpEnded(key, id: id, lastSuccess: lastSuccess)
    }

    private func waitOutInterval(for key: Key) async {
        guard let lastStart = lastStarts[key] else { return }
        let remaining = interval - (clock.now - lastStart)
        if remaining > .zero {
            await sleep(remaining)
        }
    }

    private func pumpEnded(_ key: Key, id: Int, lastSuccess: Value?) {
        guard pumpIDs[key] == id else { return }
        pumps[key] = nil
        pumpIDs[key] = nil
        if waiting[key] != nil {
            // Cancelled by `stopReporting`, then a new value arrived before this pump noticed: it gets a pump.
            startPump(for: key)
        } else if unreported.remove(key) == nil, let lastSuccess {
            drained(key, lastSuccess)
        }
    }
}
