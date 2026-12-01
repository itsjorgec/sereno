// HomeKitAdapter — the only module in the repository that imports HomeKit (PRD §5.1, ADR 0016).
// Every file in this target is wrapped in `#if canImport(HomeKit)` so the module compiles to nothing
// under plain `swift build` on macOS and to the real adapter under the Mac Catalyst app build.
#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import Foundation
    import os

    /// The HomeKit `DeviceBackend` (PRD §12, ADR 0007, ADR 0025 §1–§2).
    ///
    /// The actor drives the pure `HomeKitSession` state machine and `HomeKitStateTracker`, and performs their
    /// effects through `HomeKitBridge`, the one `@MainActor` object that holds HomeKit. Bridge callbacks arrive
    /// on one ordered stream consumed by a single pump task, so session transitions happen in delivery order;
    /// only value types cross between the bridge and the actor.
    ///
    /// Logging (subsystem `sereno.devicekit`, category `homekit`): names, ids and values are `.private`;
    /// counts, states and error codes are `.public`.
    public actor HomeKitAdapter: DeviceBackend {
        public nonisolated let id = DeviceKit.homeKitBackendID

        static let logger = Logger(subsystem: "sereno.devicekit", category: "homekit")

        private let bridge = HomeKitBridge()
        private let fanOut = EventFanOut<DeviceEvent>()
        private let homeFanOut = EventFanOut<[HomeInfo]>()
        private var session = HomeKitSession()
        private var tracker = HomeKitStateTracker()
        private var pump: Task<Void, Never>?
        /// `homeManagerDidUpdateHomes` has fired: `HMHomeManager.homes` is meaningful.
        private var homesLoaded = false
        private var hasEnumerated = false
        private var waiters: [CheckedContinuation<Void, any Error>] = []
        private var subscriptionCounts: [String: Int] = [:]
        private var retries: [String: Task<Void, Never>] = [:]
        private var settles: [HAPCharacteristicRef: Task<Void, Never>] = [:]

        /// How long after a characteristic's last notification its settle read runs (ADR 0025, 2026-11-16 note).
        static let settleDelay: Duration = .milliseconds(1500)

        public init() {}

        // MARK: DeviceBackend

        /// Starts HomeKit and returns after the first enumeration and subscription pass; throws the session's
        /// `connectionError` when access is denied or restricted.
        public func connect() async throws {
            startPump()
            await bridge.start()
            if hasEnumerated {
                return
            }
            if let error = session.connectionError {
                throw error
            }
            try await withCheckedThrowingContinuation { waiters.append($0) }
        }

        /// Every mapped device, with its current state.
        public func devices() async throws -> [Device] {
            session.devices.values
                .map { device in
                    var device = device
                    device.state = tracker.state(of: device.id)
                    device.lastSeen = tracker.lastSeen(device.id) ?? device.lastSeen
                    return device
                }
                .sorted { $0.id.rawValue < $1.id.rawValue }
        }

        /// Reads the binding's characteristics from the accessory and returns the normalised value; publishes
        /// `stateChanged` for anything the read shows HomeKit did not notify.
        public func read(_ device: Device.ID, _ cap: Capability) async throws -> JSONValue {
            try requireReachable(device, cap)
            let refs = tracker.readTargets(device, cap)
            let started = refs.map(tracker.notificationCount)
            let results = await bridge.read(refs)
            for (ref, count) in zip(refs, started) {
                switch results[ref] ?? .failure(.missing) {
                case let .success(value):
                    tracker.recordRead(value, for: ref, startedAt: count, at: Date())
                case let .failure(failure):
                    Self.logger.error("read failed code=\(failure.code, privacy: .public)")
                    throw deviceError(failure, device: device)
                }
            }
            publish(tracker.reconcile([device], at: Date()))
            return tracker.value(of: device, cap) ?? .null
        }

        /// Denormalises through `HomeKitMapping.writes` and writes each characteristic; returns what was written,
        /// normalised back (`HomeKitMapping.writtenValue`: the snapped / clamped number, ADR 0034 §6), or `value`
        /// when that does not decode. Reached only through `DeviceHub.write`; the read-only probe never calls it
        /// (checkpoint (d)).
        @discardableResult
        public func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
            let binding = try requireReachable(device, cap)
            guard let accessory = tracker.accessory(device.accessory) else { throw DeviceError.deviceNotFound(device) }
            let writes: [HAPWrite]
            do {
                writes = try HomeKitMapping.writes(value, for: binding, in: accessory)
            } catch {
                throw error.deviceError
            }
            for write in writes {
                let ref = HAPCharacteristicRef(
                    accessory: device.accessory,
                    service: write.serviceUUID,
                    characteristic: write.characteristicType
                )
                do {
                    try await bridge.write(write.value, to: ref)
                } catch {
                    Self.logger.error("write failed code=\(error.code, privacy: .public)")
                    throw deviceError(error, device: device)
                }
            }
            Self.logger.info("wrote \(cap.stringValue, privacy: .public) on \(device.rawValue, privacy: .private)")
            let written = HomeKitMapping.writtenValue(writes, for: binding, in: accessory)
            return written.isNull ? value : written
        }

        public nonisolated var events: AsyncStream<DeviceEvent> {
            fanOut.makeStream()
        }

        /// Every home of the last enumeration, with its device count (ADR 0041 §1).
        public func homes() async -> [HomeInfo] {
            session.homes
        }

        /// The home list after each enumeration that changed it (a home added, removed, renamed, or its primary or
        /// administrator flag changed).
        public nonisolated var homeUpdates: AsyncStream<[HomeInfo]> {
            homeFanOut.makeStream()
        }

        // MARK: Health and wake

        /// What the health pill and Settings › HomeKit show (DESIGN §10).
        public func healthSnapshot() -> HomeKitHealth {
            session.health
        }

        /// Re-subscribes every characteristic and reconciles every device (the app calls this on
        /// `NSWorkspace.didWakeNotification`, ADR 0025 §2).
        public func resubscribeAll() async {
            await feed(.wake)
        }
    }

    // MARK: - Bridge events and session effects

    private extension HomeKitAdapter {
        func startPump() {
            guard pump == nil else { return }
            let stream = bridge.events
            pump = Task { [weak self] in
                for await event in stream {
                    await self?.receive(event)
                }
            }
        }

        func receive(_ event: BridgeEvent) async {
            switch event {
            case let .authorization(authorization):
                Self.logger.notice("authorization=\(String(describing: authorization), privacy: .public)")
                await feed(.authorizationChanged(authorization))
                if let error = session.connectionError {
                    resumeWaiters(throwing: error)
                }
            case .homesChanged:
                homesLoaded = true
                await enumerate()
            case let .valueUpdated(ref, value, at):
                let events = tracker.characteristicUpdated(value, for: ref, at: at)
                // Every notification is an event for the health panel, also one that repeats the known value
                // (sensors do this); it already stamps the device's Last seen in the tracker.
                await feed(.eventReceived(at: at))
                publish(events)
                scheduleSettle(ref)
            case let .reachability(accessory, reachable, at):
                Self.logger.notice("reachability=\(reachable, privacy: .public) for \(accessory, privacy: .private)")
                tracker.setReachable(reachable, accessory: accessory)
                await feed(.reachabilityChanged(accessory: accessory, reachable: reachable, at: at))
                if reachable {
                    await subscribe([accessory])
                }
            }
        }

        func feed(_ event: HomeKitSession.SessionEvent) async {
            for effect in session.handle(event) {
                await perform(effect)
            }
        }

        func perform(_ effect: HomeKitSession.SessionEffect) async {
            switch effect {
            case .enumerate:
                if homesLoaded {
                    await enumerate()
                }
            case .subscribeAll:
                subscriptionCounts = [:]
                await subscribe(tracker.accessoryIDs)
            case let .emit(events):
                publish(events)
            case let .retry(accessory, delay):
                scheduleRetry(accessory, after: delay)
            case let .reconcile(ids):
                await reconcile(ids)
            }
        }

        /// Snapshots every home, reads the new devices' bound characteristics (HomeKit's cached values are
        /// empty until read) as their silent baseline, then hands the snapshots to the session.
        func enumerate() async {
            let (snapshots, homes) = await bridge.snapshot()
            Self.logger.notice("enumerated accessories=\(snapshots.count, privacy: .public)")
            let added = tracker.load(snapshots)
            let failed = await readIntoTracker(added)
            tracker.seed(added)
            Self.logger
                .notice("baseline devices=\(added.count, privacy: .public) failed=\(failed.count, privacy: .public)")
            let before = session.homes
            await feed(.homesUpdated(tracker.snapshots, homes: homes, at: Date()))
            let after = session.homes
            if after != before {
                Self.logger.notice("homes=\(after.count, privacy: .public)")
                homeFanOut.emit(after)
            }
            hasEnumerated = true
            resumeWaiters(throwing: nil)
        }

        /// Enables notifications on every bound characteristic of these accessories (unreachable ones are
        /// skipped until `accessoryDidUpdateReachability`), then reports the total count.
        func subscribe(_ accessories: [String]) async {
            let reachable = accessories.filter { tracker.accessory($0)?.isReachable == true }
            let refs = reachable.flatMap { tracker.subscriptionTargets(accessory: $0) }
            let results = await bridge.enableNotifications(refs)
            for accessory in reachable {
                let own = refs.filter { $0.accessory == accessory }
                let failures = own.compactMap { ref -> HomeKitFailure? in
                    if case let .failure(failure) = results[ref] ?? .failure(.missing) {
                        return failure
                    }
                    return nil
                }
                subscriptionCounts[accessory] = own.count - failures.count
                if let failure = failures.first {
                    Self.logger.error("subscribe failed code=\(failure.code, privacy: .public) n=\(failures.count)")
                    await feed(.subscribeFailed(accessory: accessory))
                } else {
                    await feed(.subscribeSucceeded(accessory: accessory))
                }
            }
            let total = subscriptionCounts.values.reduce(0, +)
            Self.logger.notice("subscriptions=\(total, privacy: .public)")
            await feed(.subscribed(count: total))
        }

        func scheduleRetry(_ accessory: String, after delay: TimeInterval) {
            retries[accessory]?.cancel()
            retries[accessory] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                await self?.retry(accessory)
            }
        }

        func retry(_ accessory: String) async {
            retries[accessory] = nil
            guard tracker.accessory(accessory) != nil else { return }
            await subscribe([accessory])
        }

        /// Reads the devices' bound characteristics and publishes every value that differs from the last one
        /// published (PRD §7.1 T1 missed transitions).
        /// A notification can hide a change HomeKit never notified (on then off within a second): one read of the
        /// characteristic `settleDelay` after its last notification, debounced, publishes what it missed.
        func scheduleSettle(_ ref: HAPCharacteristicRef) {
            guard tracker.settles(ref) else { return }
            settles[ref]?.cancel()
            settles[ref] = Task { [weak self] in
                try? await Task.sleep(for: Self.settleDelay)
                await self?.settle(ref)
            }
        }

        func settle(_ ref: HAPCharacteristicRef) async {
            guard !Task.isCancelled else { return }
            settles[ref] = nil
            guard tracker.settles(ref) else { return }
            let started = tracker.notificationCount(ref)
            guard case let .success(value) = await bridge.read([ref])[ref] ?? .failure(.missing) else {
                Self.logger.debug("settle read failed")
                return
            }
            let ids = tracker.recordRead(value, for: ref, startedAt: started, at: Date())
            publish(tracker.reconcile(ids, at: Date()))
        }

        func reconcile(_ ids: [DeviceID]) async {
            let failed = await readIntoTracker(ids)
            let read = Set(ids.filter { tracker.accessory($0.accessory)?.isReachable == true }.map(\.accessory))
            for accessory in read.sorted() {
                await feed(failed
                    .contains(accessory) ? .readFailed(accessory: accessory) : .readSucceeded(accessory: accessory))
            }
            publish(tracker.reconcile(ids, at: Date()))
        }

        /// Reads every bound characteristic of these devices' reachable accessories into the tracker. Returns
        /// the accessories with a failed read.
        func readIntoTracker(_ ids: [DeviceID]) async -> Set<String> {
            let refs = ids.filter { tracker.accessory($0.accessory)?.isReachable == true }
                .flatMap { tracker.readTargets($0) }
            guard !refs.isEmpty else { return [] }
            let started = refs.map(tracker.notificationCount)
            let results = await bridge.read(refs)
            var failed: Set<String> = []
            for (ref, count) in zip(refs, started) {
                switch results[ref] ?? .failure(.missing) {
                case let .success(value):
                    tracker.recordRead(value, for: ref, startedAt: count, at: Date())
                case let .failure(failure):
                    Self.logger.error("read failed code=\(failure.code, privacy: .public)")
                    failed.insert(ref.accessory)
                }
            }
            return failed
        }

        func publish(_ events: [DeviceEvent]) {
            for event in events {
                if case let .stateChanged(device, capability, value, _, _) = event {
                    Self.logger.debug(
                        """
                        stateChanged \(device.rawValue, privacy: .private) \
                        \(capability.stringValue, privacy: .public)=\(value.description, privacy: .private)
                        """
                    )
                }
                fanOut.emit(event)
            }
        }

        func resumeWaiters(throwing error: DeviceError?) {
            let pending = waiters
            waiters = []
            for waiter in pending {
                if let error {
                    waiter.resume(throwing: error)
                } else {
                    waiter.resume()
                }
            }
        }

        // MARK: Lookups and errors

        @discardableResult
        func requireReachable(_ device: DeviceID, _ cap: Capability) throws -> HAPBinding {
            guard let mapped = tracker.mappedDevice(device) else { throw DeviceError.deviceNotFound(device) }
            guard let binding = mapped.binding(for: cap) else { throw DeviceError.unsupportedCapability(device, cap) }
            guard session.devices[device]?.reachable != false else { throw DeviceError.unreachable(device) }
            return binding
        }

        /// `deviceUnreachable` for HomeKit's unreachable / communication-failure codes, otherwise
        /// `backendUnavailable` with the domain and code (never an accessory name).
        func deviceError(_ failure: HomeKitFailure, device: DeviceID) -> DeviceError {
            if failure.isUnreachable {
                return .unreachable(device)
            }
            return .backendUnavailable(backend: id, reason: "homekit_error \(failure.domain) \(failure.code)")
        }
    }
#endif
