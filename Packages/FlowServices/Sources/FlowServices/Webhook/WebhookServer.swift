// WebhookServer — the Webhook trigger's local HTTP listener: registration and lifecycle (PRD §7.1 T3, ADR 0020,
// ADR 0026 §3). Request handling lives in WebhookServer+Connection.swift.

import FlowEngine
import Foundation
import Network
import os

/// The Webhook trigger's HTTP/1.1 listener: one `NWListener` on `127.0.0.1:8642` by default, LAN opt-in, no TLS
/// (PRD §7.1 T3, ADR 0020, ADR 0026 §3).
///
/// Requests to `/hooks/<path>` are routed to the registered trigger owning `path`. The secret is checked first: a
/// missing or wrong secret and an unknown path are the same empty `401`, after the same secret-store lookup, so a
/// caller cannot tell which paths exist; only then is a method outside `methods` `405`. On the LAN each remote
/// address gets ``WebhookServerConfiguration/rateLimitPerMinute`` requests a minute, then `429`. A request that
/// passes becomes a
/// ``WebhookFire`` for the handler, whose ``WebhookOutcome`` becomes the response: `202` at once, or with
/// `wait for flow result` the Run's value as `200`, or `504` after ``WebhookServerConfiguration/waitTimeout``
/// on the injected clock. The listener starts lazily on the first registration and stops on the last removal
/// unless ``WebhookServerConfiguration/alwaysOn``. Each connection is served in its own task and carries exactly
/// one request (`Connection: close`). Only method, path, status and whether the caller is on loopback are logged.
public actor WebhookServer {
    static let logger = Logger(subsystem: "sereno.services", category: "webhook")

    let secrets: any SecretStore
    /// Called with a credential's name (never its value) after a request's secret check passes.
    let onCredentialUsed: (@Sendable (String) async -> Void)?
    let clock: any SchedulerClock
    /// The listener's settings; replaced by ``reconfigure(_:)``. Behind a lock so the nonisolated connection
    /// code reads it without hopping onto the actor (same precedent as the adapter's `EventFanOut`).
    public nonisolated var configuration: WebhookServerConfiguration {
        configurationLock.withLock { $0 }
    }

    private nonisolated let configurationLock: OSAllocatedUnfairLock<WebhookServerConfiguration>
    /// The test listener's tap: the watched paths and where observations go (ADR 0046 §1). Behind a lock so a
    /// connection checks it with one set lookup, without hopping onto the actor.
    nonisolated let tapLock = OSAllocatedUnfairLock(initialState: WebhookTap())
    let handler: @Sendable (WebhookFire) async -> WebhookOutcome
    let queue = DispatchQueue(label: "sereno.services.webhook")

    /// The listener's state, for Settings (DESIGN §10).
    public private(set) var state: WebhookServerState = .stopped
    private var routes: [String: WebhookRegistration] = [:]
    /// The test listener's routes for Flows that are off or unsaved, by path (ADR 0046 §2). A real registration on
    /// the same path shadows one (``match(path:)`` prefers it); the listener removes a shadowed route of another
    /// trigger when it reconciles, and keeps its own trigger's, so turning that Flow off never stops the listener.
    private var testRoutes: [String: WebhookTestRoute] = [:]
    private var listener: NWListener?
    /// Bumped on every start and stop so callbacks from an older listener are ignored.
    private var generation = 0
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    /// Generations of cancelled listeners whose socket the system has not released yet (`.cancelled` not seen).
    private var closing: Set<Int> = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var connections: [Int: Task<Void, Never>] = [:]
    private var nextConnectionID = 0
    /// Requests per remote address while the listener is on the LAN; reset by ``reconfigure(_:)``.
    private var rateLimiter: WebhookRateLimiter
    /// Tests only: limit loopback callers too, so the LAN-mode limit can be exercised over loopback.
    let limitsLoopback: Bool

    public init(
        secrets: any SecretStore,
        clock: any SchedulerClock,
        configuration: WebhookServerConfiguration = .init(),
        onCredentialUsed: (@Sendable (String) async -> Void)? = nil,
        handler: @escaping @Sendable (WebhookFire) async -> WebhookOutcome
    ) {
        self.init(
            secrets: secrets,
            clock: clock,
            configuration: configuration,
            onCredentialUsed: onCredentialUsed,
            limitsLoopback: false,
            handler: handler
        )
    }

    init(
        secrets: any SecretStore,
        clock: any SchedulerClock,
        configuration: WebhookServerConfiguration,
        onCredentialUsed: (@Sendable (String) async -> Void)?,
        limitsLoopback: Bool,
        handler: @escaping @Sendable (WebhookFire) async -> WebhookOutcome
    ) {
        self.secrets = secrets
        self.onCredentialUsed = onCredentialUsed
        self.clock = clock
        configurationLock = OSAllocatedUnfairLock(initialState: configuration)
        rateLimiter = WebhookRateLimiter(limit: configuration.rateLimitPerMinute)
        self.limitsLoopback = limitsLoopback
        self.handler = handler
    }

    /// Every registered trigger, sorted by path (Settings › Webhook server, DESIGN §10).
    public var registrations: [WebhookRegistration] {
        routes.values.sorted { $0.path < $1.path }
    }

    // MARK: - Registration

    /// Validates and registers (or replaces) the Webhook trigger `actionID`, starting the listener if it is the
    /// first (ADR 0026 §3), and returns the credential name holding its secret.
    ///
    /// When `secret` is absent the trigger gets `webhook.<flowSlug>.<slug>` (ADR 0026 §5), generated as 32
    /// random bytes, base64url, unless that credential already exists; with `credentialScope` the name is
    /// `webhook.<flowSlug>.<slug>.<scope>` (a Flow whose slug another home also uses, ADR 0041 §3). A listener that
    /// cannot bind does not fail the registration; it shows in ``state``.
    @discardableResult
    public func register(
        flowID: FlowID,
        actionID: ActionID,
        slug: Slug,
        flowSlug: Slug,
        config: [String: JSONValue],
        credentialScope: String? = nil
    ) async throws(WebhookRegistrationError) -> String {
        guard let decoded = WebhookConfig(config: config) else {
            throw .invalidConfig(WebhookConfig.issues(in: config))
        }
        try checkPathIsFree(decoded.path, actionID: actionID, name: "\(flowSlug).\(slug)")
        let credential = try await credentialName(
            for: decoded, flowSlug: flowSlug, slug: slug, scope: credentialScope
        )
        // Checked again: another registration may have taken the path while the secret store was awaited.
        try checkPathIsFree(decoded.path, actionID: actionID, name: "\(flowSlug).\(slug)")
        routes = routes.filter { $0.value.actionID != actionID }
        routes[decoded.path] = WebhookRegistration(
            flowID: flowID,
            actionID: actionID,
            flowSlug: flowSlug,
            slug: slug,
            path: decoded.path,
            methods: decoded.methods,
            credentialName: credential,
            respondWith: decoded.respondWith
        )
        await start()
        return credential
    }

    /// Removes the Webhook trigger `actionID`; the listener stops with the last one unless always on.
    public func unregister(actionID: ActionID) {
        routes = routes.filter { $0.value.actionID != actionID }
        stopIfIdle()
    }

    /// Stops the listener when no real route and no test route is left, unless always on.
    private func stopIfIdle() {
        if routes.isEmpty, testRoutes.isEmpty, !configuration.alwaysOn {
            stop()
        }
    }

    // MARK: - Test routes (ADR 0046 §2)

    /// Registers (or replaces) the test route of the Webhook trigger `actionID` from the open document's config and
    /// returns the credential name, resolved as ``register(flowID:actionID:slug:flowSlug:config:credentialScope:)``
    /// does (a generated secret is created when missing). Starts the listener when it is down. Refused when another
    /// trigger owns the path, really or by a test route; the same trigger's real registration shadows it.
    @discardableResult
    func registerTestRoute(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug,
        config: WebhookConfig,
        credentialScope: String?
    ) async throws(WebhookRegistrationError) -> String {
        let actionID = action.id
        let slug = action.slug
        let name = "\(flowSlug).\(slug)"
        try checkTestPathIsFree(config.path, actionID: actionID, name: name)
        let credential = try await credentialName(for: config, flowSlug: flowSlug, slug: slug, scope: credentialScope)
        try checkTestPathIsFree(config.path, actionID: actionID, name: name)
        testRoutes = testRoutes.filter { $0.value.actionID != actionID }
        testRoutes[config.path] = WebhookTestRoute(
            flowID: flowID,
            actionID: actionID,
            path: config.path,
            methods: config.methods,
            credentialName: credential
        )
        await start()
        return credential
    }

    /// Removes the test route of `actionID`; the listener stops when nothing else needs it.
    func removeTestRoute(actionID: ActionID) {
        let before = testRoutes.count
        testRoutes = testRoutes.filter { $0.value.actionID != actionID }
        if testRoutes.count != before {
            stopIfIdle()
        }
    }

    private func checkTestPathIsFree(
        _ path: String,
        actionID: ActionID,
        name: String
    ) throws(WebhookRegistrationError) {
        if let owner = routes[path], owner.actionID != actionID {
            throw .duplicatePath(path: path, existing: "\(owner.flowSlug).\(owner.slug)", new: name)
        }
        if let owner = testRoutes[path], owner.actionID != actionID {
            throw .duplicatePath(path: path, existing: owner.actionID.description, new: name)
        }
    }

    private func checkPathIsFree(_ path: String, actionID: ActionID, name: String) throws(WebhookRegistrationError) {
        if let owner = routes[path], owner.actionID != actionID {
            throw .duplicatePath(path: path, existing: "\(owner.flowSlug).\(owner.slug)", new: name)
        }
    }

    private func credentialName(
        for config: WebhookConfig,
        flowSlug: Slug,
        slug: Slug,
        scope: String?
    ) async throws(WebhookRegistrationError) -> String {
        if let named = config.secret {
            return named
        }
        let name = WebhookEvent.credentialName(flowSlug: flowSlug, slug: slug, scope: scope)
        do {
            if try await secrets.secret(named: name) == nil {
                try await secrets.setSecret(WebhookEvent.generateSecret(), named: name)
            }
        } catch {
            throw .secretStoreFailed(credential: name)
        }
        return name
    }

    /// The trigger owning `path`, if any.
    func route(path: String) -> WebhookRegistration? {
        routes[path]
    }

    /// The real trigger owning `path`, else the test route on it (ADR 0046 §2).
    func match(path: String) -> WebhookRouteMatch? {
        if let live = routes[path] {
            return .live(live)
        }
        return testRoutes[path].map(WebhookRouteMatch.test)
    }

    /// The test route on `path`, if any.
    func testRoute(path: String) -> WebhookTestRoute? {
        testRoutes[path]
    }

    // MARK: - Lifecycle

    /// Starts the listener and returns once it is listening or has failed; does nothing when already up
    /// (ADR 0026 §3). A failed listener is retried.
    /// Idempotent: while a listener is starting or up this only waits for it. A listener that was just stopped is
    /// given time to release the port first, so a stop followed by a start never races its own old socket.
    public func start() async {
        await waitForClosedListeners()
        if listener == nil {
            startListener()
        } else {
            Self.logger.debug("start ignored: a listener is already starting or up")
        }
        guard listener != nil, !isListening else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    /// Stops the listener and closes every open connection; handlers still running are cancelled.
    public func stop() {
        if let listener {
            closing.insert(generation)
            listener.cancel()
        }
        generation += 1
        listener = nil
        for task in connections.values {
            task.cancel()
        }
        connections = [:]
        state = .stopped
        resumeStartWaiters()
    }

    /// Applies new settings (Settings › Webhook server, DESIGN §10): stops the listener and closes its
    /// connections, swaps the configuration, keeps every registration, and starts again when the listener was
    /// up or starting, is now `alwaysOn`, or has registrations to serve. A port that cannot be bound shows in
    /// ``state`` as `.failed`; a later `reconfigure` retries.
    public func reconfigure(_ new: WebhookServerConfiguration) async {
        let wasUp = listener != nil
        stop()
        configurationLock.withLock { $0 = new }
        rateLimiter = WebhookRateLimiter(limit: new.rateLimitPerMinute)
        if wasUp || new.alwaysOn || !routes.isEmpty || !testRoutes.isEmpty {
            await start()
        }
    }

    private var isListening: Bool {
        if case .listening = state {
            return true
        }
        return false
    }

    private func startListener() {
        generation += 1
        let generation = generation
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let host: NWEndpoint.Host = configuration.bindLAN ? .ipv4(.any) : .ipv4(.loopback)
        let port = NWEndpoint.Port(rawValue: configuration.port) ?? .any
        parameters.requiredLocalEndpoint = .hostPort(host: host, port: port)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        // `newConnectionLimit` is deliberately left at its default (infinite): it is a budget the system spends
        // one per accepted connection and never refills, so a finite value stops the listener for good after that
        // many connections. Concurrency is bounded in `accept` instead.
        listener.stateUpdateHandler = { [weak self] state in
            let event = ListenerEvent(state)
            Task { await self?.listenerChanged(event, generation: generation) }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection, generation: generation) }
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    private func listenerChanged(_ event: ListenerEvent, generation: Int) {
        if case .cancelled = event {
            closing.remove(generation)
            resumeCloseWaitersIfDone()
        }
        guard generation == self.generation, let listener else { return }
        switch event {
        case .ready:
            state = .listening(port: listener.port?.rawValue ?? configuration.port)
            Self.logger.info("listening on port \(listener.port?.rawValue ?? 0, privacy: .public)")
        case let .failed(message):
            listener.cancel()
            self.listener = nil
            self.generation += 1
            state = .failed(message)
            Self.logger.error("listener failed: \(message, privacy: .public)")
        case .cancelled, .other:
            return
        }
        resumeStartWaiters()
    }

    private func waitForClosedListeners() async {
        while !closing.isEmpty {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                await self?.giveUpWaitingForClose()
            }
            await withCheckedContinuation { closeWaiters.append($0) }
        }
    }

    private func resumeCloseWaitersIfDone() {
        guard closing.isEmpty else { return }
        let waiters = closeWaiters
        closeWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// A cancelled listener that never reports `.cancelled` must not block the next start for good.
    private func giveUpWaitingForClose() {
        closing = []
        resumeCloseWaitersIfDone()
    }

    private func resumeStartWaiters() {
        let waiters = startWaiters
        startWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection, generation: Int) {
        guard generation == self.generation else {
            connection.cancel()
            return
        }
        // At most `maxConnections` are served at once; one more is closed at once (the caller sees a reset and may
        // retry), so a burst cannot hold more sockets or tasks than that, and the next one after a slot frees is
        // served as usual.
        let open = connections.count
        guard open < configuration.maxConnections else {
            Self.logger.info("connection refused: \(open, privacy: .public) already open")
            connection.cancel()
            return
        }
        let id = nextConnectionID
        nextConnectionID += 1
        connections[id] = Task {
            await self.serve(connection)
            self.connectionFinished(id)
        }
    }

    private func connectionFinished(_ id: Int) {
        connections[id] = nil
    }

    /// Connections being served now (tests).
    var openConnectionCount: Int {
        connections.count
    }

    /// Counts one request from `address` and answers `nil` when it is within
    /// ``WebhookServerConfiguration/rateLimitPerMinute``, else the seconds until it would be admitted again.
    func admit(_ address: String, at now: Date) -> Int? {
        rateLimiter.admit(address, at: now) ? nil : rateLimiter.retryAfter(address, at: now)
    }
}
