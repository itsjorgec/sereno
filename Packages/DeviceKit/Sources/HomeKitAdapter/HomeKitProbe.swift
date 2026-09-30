// HomeKitProbe — the read-only HomeKit diagnostics mode behind `--homekit-probe` (PRD §3 C5, §12; ADR 0025 §5).
//
// Lives in the adapter target because only it may import HomeKit (ADR 0016); the app shows its fields. It
// creates an `HMHomeManager` (which asks for Home access once) and reports authorization and home counts;
// once authorized it runs the real `HomeKitAdapter` through a `DeviceHub` and prints every device, the health
// snapshot, and every event for as long as the app runs. Read-only: nothing here writes to an accessory
// (checkpoint (d)) unless the process was ALSO launched with `--homekit-probe-allow-write`, which enables
// `writeTest` — the developer-run first write, confirmed in the UI. Console lines go to stderr unbuffered; names are
// fine there (the user's own diagnostics),
// never in `os.Logger` output.

#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import Foundation
    import HomeKit
    import Observation
    import os

    /// One line of the live event list: when it arrived and a one-line description.
    public struct ProbeEvent: Identifiable, Sendable, Hashable {
        public let id = UUID()
        public let timestamp: Date
        public let text: String
    }

    @Observable
    @MainActor
    public final class HomeKitProbe: NSObject, HMHomeManagerDelegate {
        private static let logger = Logger(subsystem: "sereno.app", category: "homekit-probe")
        private static let healthInterval: Duration = .seconds(30)

        /// `true` when the process was launched with `--homekit-probe`.
        public static let isRequested = CommandLine.arguments.contains("--homekit-probe")

        /// `true` only when launched with BOTH `--homekit-probe` and `--homekit-probe-allow-write`.
        public static let isWriteAllowed = isRequested && CommandLine.arguments.contains("--homekit-probe-allow-write")

        private static let waiting = "waiting for HomeKit…"
        private static let eventCap = 500
        private static let logCap = 2000

        public private(set) var authorization = HomeKitProbe.waiting
        public private(set) var homeSummary = "—"
        public private(set) var deviceSummary = "—"
        public private(set) var healthSummary = "—"

        /// Devices from the hub, refreshed after connect and on every device event (sorted by room, name).
        public private(set) var devices: [Device] = []
        /// Live events, newest first, capped at 500.
        public private(set) var events: [ProbeEvent] = []
        public private(set) var health: HomeKitHealth?
        /// The stderr lines, oldest first, capped at 2 000.
        public private(set) var log: [String] = []

        /// Whether the write test is enabled for this launch (see `isWriteAllowed`).
        public let allowWrite = HomeKitProbe.isWriteAllowed

        private var manager: HMHomeManager?
        private var adapterTask: Task<Void, Never>?
        private var hub: DeviceHub?
        private var adapter: HomeKitAdapter?

        override public init() {}

        public func start() {
            guard manager == nil else { return }
            let manager = HMHomeManager()
            manager.delegate = self
            self.manager = manager
            Self.logger.notice("probe started")
            emit("write_test=\(allowWrite ? "enabled" : "hidden")")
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
                emit("homes=\(homes) accessories=\(accessories)")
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
            emit("authorization=\(text)")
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
            self.adapter = adapter
            self.hub = hub
            await hub.register(adapter)
            let started = ContinuousClock.now
            await hub.connectAll()
            let elapsed = ContinuousClock.now - started
            if let error = await hub.backendError(adapter.id) {
                emit("connect failed code=\(error.code) \(error.message)")
            }
            await refreshDevices()
            emit("devices=\(devices.count) connected_in=\(elapsed.formatted(.units(allowed: [.seconds])))")
            for device in devices {
                emit(Self.describe(device))
            }
            await reportHealth(adapter)
            let stream = await hub.events()
            let ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.healthInterval)
                    await self?.reportHealth(adapter)
                }
            }
            for await event in stream {
                let line = await Self.describe(event, hub: hub)
                emit("event \(line)")
                record(ProbeEvent(timestamp: Date(), text: line))
                await refreshDevices()
            }
            ticker.cancel()
        }

        private func reportHealth(_ adapter: HomeKitAdapter) async {
            let snapshot = await adapter.healthSnapshot()
            let line = Self.describe(snapshot)
            health = snapshot
            healthSummary = line
            emit("health \(line)")
        }

        private func refreshDevices() async {
            guard let hub else { return }
            devices = await hub.devices().sorted { ($0.room ?? "", $0.name) < ($1.room ?? "", $1.name) }
            deviceSummary = "\(devices.count) device(s)"
        }

        private func record(_ event: ProbeEvent) {
            events.insert(event, at: 0)
            if events.count > Self.eventCap {
                events.removeLast(events.count - Self.eventCap)
            }
        }

        /// Console line: stderr (for `scripts/homekit-probe.sh`) and the in-app log.
        /// A console line from the UI (sheet opened, button pressed), so a failed attempt is diagnosable from the log.
        public func note(_ line: String) {
            emit("ui \(line)")
        }

        private func emit(_ line: String) {
            Self.writeStderr(line)
            log.append("homekit-probe: \(line)")
            if log.count > Self.logCap {
                log.removeFirst(log.count - Self.logCap)
            }
        }

        // MARK: - Actions

        /// Re-subscribes every characteristic notification (the adapter's wake path).
        public func resubscribeAll() async {
            guard let adapter else { return }
            emit("resubscribeAll requested")
            await adapter.resubscribeAll()
            await refreshDevices()
            await reportHealth(adapter)
        }

        /// Reconcile after a wake or a suspected missed event: re-subscribe and re-read.
        public func reconcile() async {
            emit("reconcile requested")
            await resubscribeAll()
        }

        /// Runs the C3 spike (`HMAccessorySetupManager`) and logs the one-line outcome. Never called automatically.
        public func runSetupSpike() async {
            emit("setup spike: available=\(HomeKitSetupSpike.isAvailable)")
            let result = await HomeKitSetupSpike.run()
            emit("setup spike: \(result)")
        }

        /// CHECKPOINT (d): the first real write. Runs the real `DeviceActionExecutor` (write + verify) and returns
        /// its output, or `{ "error": … }`. Only reachable when launched with `--homekit-probe-allow-write`; the UI
        /// additionally requires the user to type the device name. Nothing in automated runs calls this.
        public func writeTest(device: DeviceID, capability: Capability, value: JSONValue) async -> JSONValue {
            precondition(allowWrite, "writeTest requires --homekit-probe --homekit-probe-allow-write")
            guard let hub else { return ["error": ["code": "not_connected", "message": "The hub is not running."]] }
            emit("write_test begin device=\(device) cap=\(capability.stringValue) value=\(value)")
            let result: JSONValue
            do {
                let output = try await Self.executor(hub).execute(Self.writeInput(device, capability, value))
                result = output.output
            } catch let error as ActionError {
                result = ["error": ["code": .string(error.code), "message": .string(error.message)]]
            } catch {
                result = ["error": ["code": "unexpected", "message": .string(String(describing: error))]]
            }
            emit("write_test end result=\(result)")
            await refreshDevices()
            return result
        }

        private static func executor(_ hub: DeviceHub) -> DeviceActionExecutor {
            DeviceActionExecutor(hub: hub, clock: SystemClock())
        }

        private static func writeInput(_ device: DeviceID, _ capability: Capability, _ value: JSONValue)
            -> ExecutionInput
        {
            let action = Action(
                slug: "write_test",
                type: .deviceAction,
                name: "Write test",
                config: [
                    "device_id": .string(device.rawValue),
                    "capability": .string(capability.stringValue),
                    "value": value,
                    "verify": true,
                ]
            )
            let flow = Flow(slug: "homekit_probe_write_test", name: "HomeKit probe write test", actions: [action])
            let run = Run(flowID: flow.id, flowVersion: flow.version, startedAt: Date())
            return ExecutionInput(flow: flow, action: action, event: .null, context: [:], run: run, attempt: 1)
        }

        // MARK: - Formatting

        /// Unbuffered console line for `scripts/homekit-probe.sh` (stdout to a file is block-buffered).
        private nonisolated static func writeStderr(_ line: String) {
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
