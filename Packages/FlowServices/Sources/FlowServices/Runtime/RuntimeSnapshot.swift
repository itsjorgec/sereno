// RuntimeSnapshot — a @MainActor view of AppRuntime's status for SwiftUI (ADR 0026 §6: "FlowUI observes a
// @MainActor snapshot of it"). Polls once a second until the runtime pushes updates (task 5.5).

import Foundation
import Observation

/// Polls ``AppRuntime/status`` on an interval and publishes it for SwiftUI (ADR 0026 §6).
@MainActor
@Observable
public final class RuntimeObserver {
    /// The latest snapshot; `.stopped` with zero counts until the first poll lands.
    public private(set) var status = RuntimeStatus()

    @ObservationIgnored private let runtime: AppRuntime
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(runtime: AppRuntime, interval: Duration = .seconds(1)) {
        self.runtime = runtime
        self.interval = interval
    }

    /// Starts polling; a no-op when already polling.
    public func start() {
        guard task == nil else { return }
        let runtime = runtime
        let interval = interval
        task = Task { [weak self] in
            while !Task.isCancelled {
                let status = await runtime.status
                guard let self else { return }
                self.status = status
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Stops polling; the last snapshot stays.
    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Reads the status once, now.
    public func refresh() async {
        status = await runtime.status
    }
}
