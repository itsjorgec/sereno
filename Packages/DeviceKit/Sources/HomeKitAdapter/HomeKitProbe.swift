// HomeKitProbe — the read-only HomeKit diagnostics mode behind `--homekit-probe` (PRD §3 C5, §12; ADR 0025 §5).
//
// Lives in the adapter target because only it may import HomeKit (ADR 0016); the app shows its fields. It
// creates an `HMHomeManager` (which asks for Home access once) and reports authorization and home counts;
// once authorized it runs the real `HomeKitAdapter` through a `DeviceHub` and prints every device, the health
// snapshot, and every event for as long as the app runs. Read-only: nothing here writes to an accessory
// (checkpoint (d)). Console lines go to stderr unbuffered; names are fine there (the user's own diagnostics),
// never in `os.Logger` output.

#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import Foundation
    import HomeKit
    import Observation
    import os

    @Observable
    @MainActor
    public final class HomeKitProbe: NSObject, HMHomeManagerDelegate {
        private static let logger = Logger(subsystem: "sereno.app", category: "homekit-probe")
        private static let healthInterval: Duration = .seconds(30)

        /// `true` when the process was launched with `--homekit-probe`.
        public static let isRequested = CommandLine.arguments.contains("--homekit-probe")

        private static let waiting = "waiting for HomeKit…"

        public private(set) var authorization = HomeKitProbe.waiting
        public private(set) var homeSummary = "—"
        public private(set) var deviceSummary = "—"
        public private(set) var healthSummary = "—"

        private var manager: HMHomeManager?
        private var adapterTask: Task<Void, Never>?

        override public init() {}

        public func start() {
            guard manager == nil else { return }
            let manager = HMHomeManager()
            manager.delegate = self
            self.manager = manager
            Self.logger.notice("probe started")
        }

        public nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
            let homes = manager.homes.count
            let accessories = manager.homes.reduce(0) { $0 + $1.accessories.count }
            let status = manager.authorizationStatus
            Task { @MainActor in
                // `didUpdate status` fires only on a change; an already-authorized launch learns it here.
                if authorization == Self.waiting {
                    report(status)
                }
                homeSummary = "\(homes) home(s), \(accessories) accessor\(accessories == 1 ? "y" : "ies")"
                Self.logger.notice("homes=\(homes, privacy: .public) accessories=\(accessories, privacy: .public)")
                Self.emit("homes=\(homes) accessories=\(accessories)")
            }
        }

        public nonisolated func homeManager(
            _ manager: HMHomeManager,
            didUpdate status: HMHomeManagerAuthorizationStatus
        ) {
            Task { @MainActor in
                report(status)
            }
        }

        private func report(_ status: HMHomeManagerAuthorizationStatus) {
            let text = Self.describe(status)
            authorization = text
            Self.logger.notice("authorization=\(text, privacy: .public)")
            Self.emit("authorization=\(text)")
            if status.contains(.authorized) {
                startAdapter()
            }
        }

        // MARK: - Adapter console

        private func startAdapter() {
            guard adapterTask == nil else { return }
            adapterTask = Task { await runAdapter() }
        }

        private func runAdapter() async {
            let adapter = HomeKitAdapter()
            let hub = DeviceHub()
            await hub.register(adapter)
            let started = ContinuousClock.now
            await hub.connectAll()
            let elapsed = ContinuousClock.now - started
            if let error = await hub.backendError(adapter.id) {
                Self.emit("connect failed code=\(error.code) \(error.message)")
            }
            let devices = await hub.devices().sorted { ($0.room ?? "", $0.name) < ($1.room ?? "", $1.name) }
            deviceSummary = "\(devices.count) device(s)"
            Self.emit("devices=\(devices.count) connected_in=\(elapsed.formatted(.units(allowed: [.seconds])))")
            for device in devices {
                Self.emit(Self.describe(device))
            }
            await reportHealth(adapter)
            let events = await hub.events()
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.healthInterval)
                    await self?.reportHealth(adapter)
                }
            }
            for await event in events {
                let line = await Self.describe(event, hub: hub)
                Self.emit("event \(line)")
            }
            ticker.cancel()
        }

        private func reportHealth(_ adapter: HomeKitAdapter) async {
            let health = await adapter.healthSnapshot()
            let line = Self.describe(health)
            healthSummary = line
            Self.emit("health \(line)")
        }

        // MARK: - Formatting

        /// Unbuffered console line for `scripts/homekit-probe.sh` (stdout to a file is block-buffered).
        private nonisolated static func emit(_ line: String) {
            FileHandle.standardError.write(Data("homekit-probe: \(line)\n".utf8))
        }

        private nonisolated static func describe(_ device: Device) -> String {
            let caps = device.capabilities.map(\.stringValue).joined(separator: ",")
            let state = device.state.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
            return "device id=\(device.id) type=\(device.type.rawValue) name=\"\(device.name)\" "
                + "room=\"\(device.room ?? "")\" reachable=\(device.reachable) caps=[\(caps)] state={\(state)}"
        }

        private nonisolated static func describe(_ health: HomeKitHealth) -> String {
            let lastEvent = health.lastEventAt.map { $0.formatted(.iso8601) } ?? "none"
            return "state=\(health.state) authorization=\(health.authorization) homes=\"\(health.homeName ?? "")\" "
                + "subscriptions=\(health.subscriptionCount) reachable=\(health.reachableCount) "
                + "unreachable=\(health.unreachableCount) lastEvent=\(lastEvent) "
                + "lastError=\"\(health.lastError ?? "")\""
        }

        private nonisolated static func describe(_ event: DeviceEvent, hub: DeviceHub) async -> String {
            switch event {
            case let .stateChanged(device, capability, value, previous, _):
                let name = await hub.device(device)?.name ?? "?"
                return "stateChanged name=\"\(name)\" cap=\(capability.stringValue) value=\(value) "
                    + "previous=\(previous.map(\.description) ?? "none") id=\(device)"
            case let .reachabilityChanged(device, reachable, _):
                let name = await hub.device(device)?.name ?? "?"
                return "reachabilityChanged name=\"\(name)\" reachable=\(reachable) id=\(device)"
            case let .deviceAdded(device):
                return "deviceAdded \(describe(device))"
            case let .deviceRemoved(device):
                return "deviceRemoved id=\(device)"
            case let .backendStateChanged(backend, state):
                return "backendStateChanged backend=\(backend) state=\(state)"
            }
        }

        private nonisolated static func describe(_ status: HMHomeManagerAuthorizationStatus) -> String {
            var parts: [String] = []
            if status.contains(.determined) {
                parts.append("determined")
            }
            if status.contains(.restricted) {
                parts.append("restricted")
            }
            if status.contains(.authorized) {
                parts.append("authorized")
            }
            return parts.isEmpty ? "not determined" : parts.joined(separator: ", ")
        }
    }
#endif
