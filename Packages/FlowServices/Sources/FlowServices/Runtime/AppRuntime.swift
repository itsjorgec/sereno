// AppRuntime — the composition root's engine: stores, device hub, executors, runner and trigger sources
// assembled into one running system (PRD §5.2; ADR 0026 §6). Trigger bookkeeping is in AppRuntime+Triggers.

import DeviceKit
import FlowEngine
import FlowStore
import Foundation
import os

/// Where the runtime keeps its data and how the Webhook and MCP listeners are set up (ADR 0026 §6, ADR 0039 §1).
public struct AppRuntimeConfiguration: Sendable {
    /// The SQLite file; `nil` opens an in-memory database (tests, previews).
    public var databaseURL: URL?
    public var webhook: WebhookServerConfiguration
    /// The MCP server's defaults (off, port 8643); the stored `mcp.*` settings override `enabled` and `port`.
    public var mcp: MCPServerConfiguration
    /// Builds the MCP token store over the opened database (`KeychainMCPTokenStore` by default; tests pass
    /// `InMemoryMCPTokenStore`). The token is not a credential and never touches the database (ADR 0039 §3).
    public var mcpTokens: @Sendable (AppDatabase) -> any MCPTokenStore
    /// The approvals listener's limits; its port is the stored `approvals.port` when one is stored (ADR 0040 §5).
    public var approvals: ApprovalServerConfiguration
    /// Receives the `approvals:` console lines (the os log by default; tests collect them).
    public var approvalsLog: @Sendable (String) -> Void
    /// The bundled Docs pages and skill examples MCP's `list_docs` / `read_doc` read (ADR 0043 §8); the app
    /// bundle's `guides/` and `examples/` by default, so the App passes nothing.
    public var docs: MCPDocsLocation

    public init(
        databaseURL: URL? = nil,
        webhook: WebhookServerConfiguration = .init(),
        mcp: MCPServerConfiguration = .init(),
        mcpTokens: @escaping @Sendable (AppDatabase) -> any MCPTokenStore = AppRuntimeConfiguration.keychainMCPTokens,
        approvals: ApprovalServerConfiguration = .init(),
        approvalsLog: @escaping @Sendable (String) -> Void = ApprovalsLog.osLog,
        docs: MCPDocsLocation = .bundled()
    ) {
        self.databaseURL = databaseURL
        self.webhook = webhook
        self.mcp = mcp
        self.mcpTokens = mcpTokens
        self.approvals = approvals
        self.approvalsLog = approvalsLog
        self.docs = docs
    }

    /// The app's token store: the data-protection Keychain, service `<bundle id>.mcp` (ADR 0039 §3).
    public static let keychainMCPTokens: @Sendable (AppDatabase) -> any MCPTokenStore = { _ in
        #if canImport(Security)
            KeychainMCPTokenStore()
        #else
            InMemoryMCPTokenStore()
        #endif
    }
}

/// Why a runtime call could not proceed.
public enum AppRuntimeError: Error, Sendable, Hashable {
    /// The call needs a started runtime.
    case notRunning
    /// `setEnabled` named a Flow the store does not have.
    case flowNotFound(FlowID)
}

/// Everything `start()` builds, kept together so a stopped runtime holds none of it.
struct RuntimeSystem: Sendable {
    let database: AppDatabase
    let flows: FlowRepository
    let runs: RunRepository
    let secrets: any SecretStore
    let hub: DeviceHub
    let store: ObservedRunStore
    let coordinator: RunCoordinator
    let scheduler: HomeSchedulers
    let deviceSource: DeviceEventSource
    let webhook: WebhookServer
    /// The Webhook trigger's test listener over `webhook` (ADR 0046 §1).
    let webhookListener: WebhookTestListener
    let deviceLog: DeviceLogRepository
    let recorder: DeviceEventRecorder
    let mcp: MCPServer
    let mcpTokens: any MCPTokenStore
    let approvals: ApprovalCoordinator
    let approvalServer: ApprovalServer
}

/// The running system (PRD §5.2, ADR 0026 §6). The App constructs it with the HomeKit adapter as a backend
/// (FlowServices never imports HomeKit, ADR 0016) and FlowUI observes it through ``RuntimeObserver``.
///
/// `start()` runs the launch sequence: open and migrate the database, end runs a previous launch left
/// `running` (`app_restart`, ADR 0023 §4), apply retention, build the secret store, register and connect every
/// backend, build the executors (pure + Store + Device Action + HTTP Request + Notify, ADR 0023 §5), the
/// `RunCoordinator`, `Scheduler`, `DeviceEventSource` and `WebhookServer`, register the triggers of every enabled
/// Flow, then start the scheduler and the device source — and the runtime is `.running`. The
/// ``DeviceEventRecorder`` starts before the backends connect and refreshes `devices_cache` once they have; the
/// launch retention pass prunes the device log and user tables as well as the runs (ADR 0030 §4, ADR 0032 §3).
/// Backends connect in a child task started before the triggers register (HomeKit takes ~8 s on a real Home,
/// PLAN slice 4), so
/// `start()` never waits for them: Device Event triggers accept devices the hub does not know yet, the status
/// reports the backends `connecting` meanwhile, and once `connectAll()` returns the device source reconciles so
/// its triggers see the connected baseline. A trigger that cannot register is reported in
/// ``RuntimeStatus/triggerIssues``, never thrown, and never blocks the others.
public actor AppRuntime {
    static let logger = Logger(subsystem: "sereno.services", category: "runtime")

    let configuration: AppRuntimeConfiguration
    let backends: [any DeviceBackend]
    let clock: any SchedulerClock
    let notificationChannels: [any NotificationChannel]
    let approvalChannels: [any ApprovalChannel]
    let approvalHandlers: [any ApprovalInboundHandler]
    let transport: any HTTPTransport
    /// The scripts folder and `NSUserUnixTask` through the bridge (ADR 0042 §3); `UnavailableCommandHost` by default.
    let commandHost: any CommandHost
    /// Builds the approval store over the opened database (the App passes `{ $0 }`, FlowStore's `AppDatabase:
    /// CommandApprovalStore`); the default fails closed: no approval reads back, none can be written (ADR 0042 §8).
    let makeCommandApprovals: @Sendable (AppDatabase) -> any CommandApprovalStore
    /// The command catalog: approvals (MAC-checked), busy and abandoned sets, the four-run cap (ADR 0042 §3, §6).
    /// Built here, not in `start()`, so a timed-out script stays busy across a stop/start.
    let commands: CommandCatalog
    /// The Docs pages behind MCP's `list_docs` / `read_doc`, read once on first use and kept across stop/start.
    nonisolated let docs: MCPDocs
    let makeSecrets: @Sendable (AppDatabase) -> any SecretStore
    let makeRunStore: (@Sendable (AppDatabase) -> any RunStore)?
    let onEvent: (@Sendable (RuntimeEvent) -> Void)?
    /// Every run event, for FlowUI's observers (ADR 0027 §3); `events()` subscribes.
    nonisolated let bus: RuntimeEventBus
    /// Every device-log flush and prune, for the Data tab (``deviceLogFlushes()``); owned here rather than by the
    /// recorder so a subscription made before `start()` or across a restart keeps working.
    nonisolated let deviceLogBus = DeviceLogFlushBus()

    var system: RuntimeSystem?
    /// `hub.connectAll()` then `deviceSource.reconcile()`, running from `start()`; `nil` once it finished.
    var connectTask: Task<Void, Never>?
    /// Follows `hub.homeChanges()` into the `homes` cache and the home assignment pass (`AppRuntime+Homes.swift`).
    var homeTask: Task<Void, Never>?
    /// The latest home sync (`syncHomes`); each one waits for the one before, so two passes never interleave.
    var homeSync: Task<HomeAssignment?, Never>?
    /// Bumped on every start so a connect task from an earlier start cannot clear a newer one.
    var generation = 0
    var state: RuntimeStatus.State = .stopped
    /// Every stored Flow's slug and enabled flag, for counts and event lines.
    var known: [FlowID: KnownFlow] = [:]
    /// The Flows whose triggers are registered, as registered; handlers start runs of exactly these.
    var registeredFlows: [FlowID: Flow] = [:]
    /// The registered trigger actions of each Flow, with their type, for unregistering and counting.
    var registered: [FlowID: [ActionID: ActionType]] = [:]
    var issues: [TriggerIssue] = []
    /// Set once `reloadFlows()` applied every stored Flow; the home assignment pass waits for it (ADR 0041 §10).
    var flowsLoaded = false
    /// Set once `hub.connectAll()` returned in this start, so every backend's devices are in the hub. The home
    /// assignment pass waits for it too: HomeKit reports its homes (`homeUpdates`) before the hub has fetched the
    /// devices, and a pass then would see no device of any home and send every Flow to the primary home for good.
    var devicesConnected = false
    /// Mac approval answers and lookups that arrived before the store was open (`AppRuntime+Approvals.swift`).
    var macAnswers = MacAnswerInbox()

    /// - Parameters:
    ///   - backends: registered with the `DeviceHub` in order (the App passes `HomeKitAdapter()`).
    ///   - clock: the time source of the runner, scheduler, device source, listener and Device Action verify.
    ///   - notificationChannels: Notify's channels (`MacNotificationChannel` in the app).
    ///   - transport: HTTP Request's transport.
    ///   - secrets: builds the credential store over the opened database (`KeychainSecretStore` in the app).
    ///   - runStore: replaces `RunRepository` as the store the observing wrapper forwards to — a test hook.
    ///   - commandHost: Run Command's host (the App's `BridgeCommandHost`, ADR 0042 §3); none by default, which makes
    ///     every run `command_unavailable`.
    ///   - commandApprovals: builds the approval store over the opened database; the default fails closed, so no
    ///     command runs unless the host passes the real store (ADR 0042 §8).
    ///   - commandApprovalKeys: where the approval MAC key lives (the data-protection Keychain by default).
    ///   - onEvent: every run start/finish, execution finish and store write failure (`--run-fixture` console).
    public init(
        configuration: AppRuntimeConfiguration,
        backends: [any DeviceBackend],
        clock: any SchedulerClock = SystemClock(),
        notificationChannels: [any NotificationChannel],
        transport: any HTTPTransport = URLSessionTransport(),
        secrets: @escaping @Sendable (AppDatabase) -> any SecretStore,
        runStore: (@Sendable (AppDatabase) -> any RunStore)? = nil,
        approvalChannels: [any ApprovalChannel] = [],
        approvalHandlers: [any ApprovalInboundHandler] = [],
        commandHost: any CommandHost = UnavailableCommandHost(),
        commandApprovals: @escaping @Sendable (AppDatabase) -> any CommandApprovalStore = { _ in
            UnavailableCommandApprovalStore()
        },
        commandApprovalKeys: any CommandApprovalKeyStore = AppRuntime.keychainCommandApprovalKeys(),
        onEvent: (@Sendable (RuntimeEvent) -> Void)? = nil
    ) {
        self.configuration = configuration
        self.backends = backends
        self.clock = clock
        self.notificationChannels = notificationChannels
        self.approvalChannels = approvalChannels
        self.approvalHandlers = approvalHandlers
        self.transport = transport
        self.commandHost = commandHost
        makeCommandApprovals = commandApprovals
        let bus = RuntimeEventBus()
        self.bus = bus
        commands = CommandCatalog(host: commandHost, keys: commandApprovalKeys) { bus.publish(.commandsChanged) }
        docs = MCPDocs(location: configuration.docs)
        makeSecrets = secrets
        makeRunStore = runStore
        self.onEvent = onEvent
    }

    // MARK: - Lifecycle

    /// Runs the launch sequence (ADR 0026 §6); a no-op unless stopped. A failure to open the database or to
    /// end interrupted runs leaves the runtime `.failed` with the message.
    public func start() async {
        guard system == nil, state != .starting else { return }
        state = .starting
        do {
            let system = try await build()
            self.system = system
            generation += 1
            let generation = generation
            // The owner's capability aliases are in the hub before any device is handed out (ADR 0037 §7).
            await loadCapabilityAliases(into: system)
            // Subscribed before the backends connect, so HomeKit's first enumeration is recorded (ADR 0030).
            await system.recorder.start()
            // Subscribed before the backends connect, so the first report of the homes is seen (ADR 0041 §10).
            homeTask = await watchHomes(system)
            connectTask = Task { [weak self] in
                await system.hub.connectAll()
                await self?.markDevicesConnected(generation: generation)
                await self?.syncHomes(system)
                await system.recorder.refreshDevices()
                await system.deviceSource.reconcile()
                await self?.didConnect(generation: generation)
            }
            await reloadFlows()
            await system.scheduler.start()
            await system.deviceSource.start()
            await startMCPIfEnabled(system)
            // Questions whose run ended without pausing (`app_restart` before the `waiting` record) resume nothing.
            await system.approvals.withdrawOrphans()
            // Answers clicked before the store was open, while their tokens are still the stored ones (ADR 0040 §4(a)).
            await openMacAnswers(system, generation: generation)
            // After `markInterruptedRuns` (in `build`) and the Flows: expired questions resolve, pending ones re-arm.
            await system.approvals.reconcile(repost: true)
            await refreshApprovalListener(system)
            state = .running
            let flowCount = known.count
            Self.logger.notice("runtime running flows=\(flowCount, privacy: .public)")
            requestNotificationAuthorizationIfNeeded()
        } catch {
            state = .failed(String(describing: error))
            failMacAnswers()
            Self.logger.error("runtime failed to start: \(String(describing: error), privacy: .public)")
        }
    }

    /// Stops in order: the Webhook listener, the scheduler, the device source, every running run (awaited to its
    /// `aborted` record), the device event recorder (flushing its buffer), then the hub (ADR 0026 §6). The database
    /// stays on disk; `start()` builds anew.
    public func stop() async {
        guard let system else { return }
        self.system = nil
        connectTask?.cancel()
        connectTask = nil
        homeTask?.cancel()
        homeTask = nil
        await system.mcp.stop()
        await system.approvalServer.stop()
        await system.approvals.stop()
        await system.webhookListener.stopAll(reason: .runtimeStopped)
        await system.webhook.stop()
        await system.scheduler.stop()
        await system.deviceSource.stop()
        // Queued runs are unknown to the store wrapper; cancelAll covers them as well as the running ones.
        let running = await system.store.runningRunIDs
        await system.coordinator.cancelAll()
        for id in running {
            _ = await system.coordinator.completion(of: id)
        }
        await system.recorder.stop()
        await system.hub.shutdown()
        await commands.attach(nil)
        registered = [:]
        registeredFlows = [:]
        flowsLoaded = false
        devicesConnected = false
        issues = []
        state = .stopped
    }

    /// The Mac woke or its clock changed: the scheduler recomputes, the device source reconciles by state diff,
    /// and every ``ResubscribingBackend`` re-subscribes (ADR 0024, ADR 0025 §2, ADR 0026 §6).
    public func wake() async {
        guard let system else { return }
        await system.scheduler.wake()
        await system.deviceSource.reconcile()
        await system.approvals.reconcile(repost: true)
        for case let backend as any ResubscribingBackend in backends {
            await backend.resubscribeAll()
        }
    }

    // MARK: - Events

    /// Every run start/finish, execution finish and store write failure from now on, in order (ADR 0027 §3).
    /// Independent of `onEvent`; any number of subscribers.
    public nonisolated func events() -> AsyncStream<RuntimeEvent> {
        bus.events()
    }

    // MARK: - Notifications

    /// The most restrictive permission across the channels (`denied` < `notDetermined` < `authorized`).
    public func notificationAuthorization() async -> NotificationAuthorization {
        var result = NotificationAuthorization.authorized
        for channel in notificationChannels {
            result = await min(result, channel.authorization())
        }
        return result
    }

    /// Shows the system prompt if it has not been shown (Settings › Notifications "Allow"; DESIGN §10).
    public func requestNotificationAuthorization() async -> NotificationAuthorization {
        var result = NotificationAuthorization.authorized
        for channel in notificationChannels {
            result = await min(result, channel.requestAuthorization())
        }
        return result
    }

    /// Asks once, off the run path, when an enabled Flow has an enabled Notify action, so the first Notify run
    /// never waits on the dialog (PLAN slice-5 open item: a 39 s timeout).
    private func requestNotificationAuthorizationIfNeeded() {
        let needsNotifications = registeredFlows.values.contains { flow in
            flow.actions.contains { $0.type == .notify && $0.enabled }
        }
        guard needsNotifications else { return }
        let channels = notificationChannels
        Task.detached {
            for channel in channels {
                _ = await channel.requestAuthorization()
            }
        }
    }

    // MARK: - Status

    /// A snapshot for the diagnostics strip (ADR 0026 §6).
    public var status: RuntimeStatus {
        get async {
            var status = RuntimeStatus()
            status.state = state
            status.flowCount = known.count
            status.enabledFlowCount = known.values.count(where: \.enabled)
            for types in registered.values {
                for type in types.values {
                    status.registeredTriggers[type.rawValue, default: 0] += 1
                }
            }
            status.triggerIssues = issues
            guard let system else { return status }
            for backend in backends {
                let state = await system.hub.backendState(backend.id)
                status.backendStates[backend.id] = connectTask != nil && state == .disconnected ? .connecting : state
            }
            status.deviceCount = await system.hub.devices().count
            for case let backend as any HealthReporting in backends {
                status.homeKitHealth = await backend.healthSnapshot()
                break
            }
            status.runningRuns = await system.store.runningRunIDs.count
            status.waitingRuns = await (try? system.runs.waitingRunCount()) ?? 0
            status.approvals = await approvalsStatus(system)
            status.homes = await homesStatus(system)
            status.lastRun = await system.store.lastRun
            status.storeWriteFailures = await system.store.writeFailures
            status.webhook = await system.webhook.state
            status.mcp = await system.mcp.status
            return status
        }
    }

    /// The hub the runtime drives, for views that list devices; `nil` while stopped.
    public var deviceHub: DeviceHub? {
        system?.hub
    }

    /// The run history store, for the runs drawer and tests; `nil` while stopped.
    public var runRepository: RunRepository? {
        system?.runs
    }

    /// The Flow store, for the editor and tests; `nil` while stopped.
    public var flowRepository: FlowRepository? {
        system?.flows
    }

    /// The open database, for Settings and the Data tab (ADR 0027 §3); `nil` while stopped.
    public var database: AppDatabase? {
        system?.database
    }

    /// Credential metadata (name, kind, created, last used), for the Credentials view; `nil` while stopped.
    public var credentialRepository: CredentialRepository? {
        system.map { CredentialRepository(database: $0.database) }
    }

    /// The secret values' store (Keychain in the app), for the Credentials view's new/edit sheet; `nil` while
    /// stopped. Values never leave it except into an HTTP request or a Webhook check (ADR 0019).
    public var secretStore: (any SecretStore)? {
        system?.secrets
    }

    /// The `user_*` tables, for the Data tab; `nil` while stopped.
    public var userTables: UserTables? {
        system.map { UserTables(database: $0.database) }
    }

    // MARK: - Building

    private func build() async throws -> RuntimeSystem {
        let database = try configuration.databaseURL.map { try AppDatabase.open(at: $0) } ?? AppDatabase.inMemory()
        let runs = RunRepository(database: database)
        let now = await clock.now
        let interrupted = try await runs.markInterruptedRuns(at: now)
        if interrupted > 0 {
            Self.logger.notice("marked \(interrupted, privacy: .public) interrupted runs app_restart")
        }
        do {
            try await runs.applyRetention(now: now)
        } catch {
            Self.logger.error("retention failed: \(String(describing: error), privacy: .public)")
        }
        let deviceLog = DeviceLogRepository(database: database)
        await Self.applyLogRetention(database: database, deviceLog: deviceLog, now: now)
        let secrets = makeSecrets(database)
        let hub = DeviceHub()
        for backend in backends {
            await hub.register(backend)
        }
        let bus = bus
        let onEvent = onEvent
        let store = ObservedRunStore(
            base: makeRunStore?(database) ?? runs,
            flowSlug: { [weak self] id in await self?.slug(of: id) ?? id.description },
            onEvent: { event in
                bus.publish(event)
                onEvent?(event)
            }
        )
        let approvals = makeApprovalCoordinator(database: database, secrets: secrets)
        await commands.attach(makeCommandApprovals(database))
        var runExecutors = executors(database: database, hub: hub, secrets: secrets)
        runExecutors.register(ApprovalExecutor(coordinator: approvals), for: .approval)
        let coordinator = await RunCoordinator(
            flows: RepositoryFlowProvider(repository: FlowRepository(database: database)),
            executors: runExecutors,
            store: store,
            environment: RuntimeEnvironment(
                location: SettingsLocationProvider(database: database), secrets: secrets,
                homes: HomeRepository(database: database)
            ),
            clock: clock,
            maxConcurrentRuns: (try? database.maxConcurrentRuns()) ?? SettingsDefault.maxConcurrentRuns
        )
        await approvals.attach(coordinator)
        let webhook = await makeWebhookServer(
            secrets: secrets,
            database: database,
            configuration: Self.webhookConfiguration(from: database, defaults: configuration.webhook)
        )
        return await RuntimeSystem(
            database: database,
            flows: FlowRepository(database: database),
            runs: runs,
            secrets: secrets,
            hub: hub,
            store: store,
            coordinator: coordinator,
            scheduler: makeScheduler(database: database),
            deviceSource: makeDeviceSource(hub: hub),
            webhook: webhook,
            webhookListener: WebhookTestListener(
                server: webhook, secrets: secrets, clock: clock,
                flowName: { [weak self] id in await self?.webhookListenFlowName(id) ?? id.description }
            ),
            deviceLog: deviceLog,
            recorder: DeviceEventRecorder(
                hub: hub, repository: deviceLog, clock: clock, flushBus: deviceLogBus,
                onFlowsRewritten: { [weak self] ids in await self?.flowsRewritten(ids) }
            ),
            mcp: makeMCPServer(configuration: Self.mcpConfiguration(from: database, defaults: configuration.mcp)),
            mcpTokens: configuration.mcpTokens(database),
            approvals: approvals,
            approvalServer: makeApprovalServer(
                configuration: Self.approvalServerConfiguration(from: database, defaults: configuration.approvals),
                secrets: secrets
            )
        )
    }

    /// The device log's and the user tables' retention at launch; failures are logged, never thrown.
    private static func applyLogRetention(database: AppDatabase, deviceLog: DeviceLogRepository, now: Date) async {
        do {
            let pruned = try await deviceLog.applyRetention(now: now)
            let deleted = pruned.rowsDeleted
            if deleted > 0 {
                Self.logger.notice("device log pruned rows=\(deleted, privacy: .public)")
            }
        } catch {
            logger.error("device log retention failed: \(String(describing: error), privacy: .public)")
        }
        do {
            let pruned = try await UserTables(database: database).applyRetention(now: now)
            let tableCount = pruned.count
            let rows = pruned.values.reduce(0, +)
            if rows > 0 {
                Self.logger.notice(
                    "user tables pruned tables=\(tableCount, privacy: .public) rows=\(rows, privacy: .public)"
                )
            }
        } catch {
            logger.error("user table retention failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Pure + Store + Device Action + HTTP Request + Notify + Run Command (ADR 0023 §5, ADR 0026 §6, ADR 0042 §3); Send
    /// to Flow is attached
    /// by the coordinator.
    func executors(database: AppDatabase, hub: DeviceHub, secrets: any SecretStore) -> ActionExecutors {
        var executors = ActionExecutors.pure(clock: clock)
        executors.register(StoreExecutor(database: database), for: .store)
        executors.register(DeviceActionExecutor(hub: hub, clock: clock), for: .deviceAction)
        executors.register(HTTPRequestExecutor(
            transport: transport, secrets: secrets, onCredentialUsed: Self.credentialUsed(in: database)
        ), for: .httpRequest)
        executors.register(
            NotifyExecutor(channels: notificationChannels, homeSubtitle: Self.homeSubtitle(in: database)),
            for: .notify
        )
        executors.register(RunCommandExecutor(catalog: commands), for: .runCommand)
        return executors
    }

    /// Stamps a credential's "last used" time (Settings › Credentials). The name only; never the value.
    static func credentialUsed(in database: AppDatabase) -> @Sendable (String) async -> Void {
        let repository = CredentialRepository(database: database)
        return { name in try? await repository.touchLastUsed(named: name) }
    }

    private func makeScheduler(database: AppDatabase) -> HomeSchedulers {
        HomeSchedulers(clock: clock, database: database) { [weak self] fire in
            _ = await self?.startRun(flowID: fire.flowID, actionID: fire.actionID, event: fire.event)
        }
    }

    private func makeDeviceSource(hub: DeviceHub) -> DeviceEventSource {
        DeviceEventSource(hub: hub, clock: clock) { [weak self] fire in
            _ = await self?.startRun(flowID: fire.flowID, actionID: fire.actionID, event: fire.event)
        }
    }

    /// The listener over the stored Settings › Webhook server values (`webhook.*`), falling back to the
    /// runtime configuration.
    private func makeWebhookServer(
        secrets: any SecretStore,
        database: AppDatabase,
        configuration: WebhookServerConfiguration
    ) -> WebhookServer {
        WebhookServer(
            secrets: secrets, clock: clock, configuration: configuration,
            onCredentialUsed: Self.credentialUsed(in: database)
        ) { [weak self] fire in
            await self?.handleWebhook(fire) ?? .failed("Sereno is shutting down.")
        }
    }

    /// The diagnostics `device_log` block (ADR 0030 §5): counts, size, span, drop count and the enabled flag.
    func deviceLogSection(_ system: RuntimeSystem, into report: inout DiagnosticsReport) async {
        do {
            let stats = try await system.deviceLog.stats()
            let enabled = try await system.database.deviceLogEnabled()
            let dropped = await system.recorder.stats().dropped
            report.deviceLog = DiagnosticsReport.DeviceLogSummary(
                rows: stats.rows, bytes: stats.bytes, dropped: dropped, oldest: stats.oldest, newest: stats.newest,
                enabled: enabled
            )
        } catch {
            report.errors.append("device log: \(error)")
        }
    }

    private func markDevicesConnected(generation: Int) {
        guard generation == self.generation else { return }
        devicesConnected = true
    }

    private func didConnect(generation: Int) {
        guard generation == self.generation else { return }
        connectTask = nil
        Self.logger.notice("backends connected")
    }

    func slug(of id: FlowID) -> String {
        known[id]?.slug ?? id.description
    }
}
