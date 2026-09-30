// RunLimiter — the global cap on runs executing at once (PRD §5.2; ADR 0017, ADR 0023 §4).

/// A counting semaphore with FIFO hand-off that caps how many runs execute concurrently across every Flow
/// (default 8, settings key `runner.max_concurrent_runs`; PRD §5.2, ADR 0023 §4).
///
/// A run takes a slot with ``acquire()`` before its first execution and gives it back with ``release()``
/// when it ends. A run blocked on a Send to Flow `wait` releases its slot for the duration and takes one back
/// with ``reacquire()``, which jumps the queue and ignores cancellation so the slot accounting of the run
/// stays balanced and nested waits cannot deadlock the limiter (ADR 0023 §4).
actor RunLimiter {
    /// The default number of slots (PRD §5.2).
    static let defaultSlots = 8

    private struct Waiter {
        let id: Int
        let continuation: CheckedContinuation<Void, any Error>
    }

    /// How many runs may execute at once; at least 1.
    nonisolated let capacity: Int
    private var available: Int
    /// Runs coming back from a Send to Flow `wait`; served before ``waiters``.
    private var resuming: [CheckedContinuation<Void, Never>] = []
    private var waiters: [Waiter] = []
    private var nextID = 0

    init(slots: Int = RunLimiter.defaultSlots) {
        capacity = max(1, slots)
        available = capacity
    }

    /// Slots currently held.
    var inUse: Int {
        capacity - available
    }

    /// Runs queued for a slot.
    var waiting: Int {
        waiters.count + resuming.count
    }

    /// Takes a slot, suspending in arrival order while none is free. Throws `CancellationError` when the
    /// calling task is cancelled before it gets one (the slot is then not held).
    func acquire() async throws {
        if available > 0 {
            available -= 1
            return
        }
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(id: id, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id) }
        }
    }

    /// Takes a slot back after a Send to Flow `wait` (ADR 0023 §4): ahead of every run that has not started,
    /// and not interruptible, so a run that held a slot always holds one again when this returns.
    func reacquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { resuming.append($0) }
    }

    /// Gives a slot back, handing it straight to the longest-waiting run when there is one.
    func release() {
        if !resuming.isEmpty {
            resuming.removeFirst().resume()
        } else if !waiters.isEmpty {
            waiters.removeFirst().continuation.resume()
        } else {
            available = min(capacity, available + 1)
        }
    }

    private func cancelWaiter(_ id: Int) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}
