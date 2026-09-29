// HomeKitAdapter — the only module in the repository that imports HomeKit (PRD §5.1, ADR 0016).
// Every file in this target is wrapped in `#if canImport(HomeKit)` so the module compiles to nothing
// under plain `swift build` on macOS and to the real adapter under the Mac Catalyst app build.
#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import HomeKit

    /// Guarded placeholder `DeviceBackend` for HomeKit (PRD §12, ADR 0007). The real
    /// `HMHomeManager`-backed implementation (discovery, subscriptions, read/write/verify, health
    /// panel) lands in Phase 1 step 3, gated on checkpoint (d) — "before the first HomeKit write to
    /// a real device" (`docs/PLAN.md` "Phase 1 — slice 1"). Until then every operation reports
    /// `DeviceError.backendUnavailable` so callers (`DeviceHub`, `FlowEngine`) see a real, typed
    /// failure instead of silently doing nothing.
    public actor HomeKitAdapter: DeviceBackend {
        public nonisolated let id = DeviceKit.homeKitBackendID

        public init() {}

        public func connect() async throws {
            throw unavailable()
        }

        public func devices() async throws -> [Device] {
            []
        }

        public func read(_ device: Device.ID, _ cap: Capability) async throws -> JSONValue {
            throw unavailable()
        }

        public func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws {
            throw unavailable()
        }

        public nonisolated var events: AsyncStream<DeviceEvent> {
            AsyncStream { continuation in continuation.finish() }
        }

        private func unavailable() -> DeviceError {
            .backendUnavailable(
                backend: id,
                reason: "HomeKitAdapter is implemented in Phase 1 step 3 (checkpoint (d))"
            )
        }
    }
#endif
