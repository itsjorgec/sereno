// ApprovalServer — the approvals listener (ADR 0040 §5): a sibling of `WebhookServer` and `MCPServer` on
// `127.0.0.1:8645`, serving exactly `POST /approvals/slack`, `/approvals/discord`, `/approvals/teams` and
// `GET /approvals/health?check=<nonce>`. Request handling is in `ApprovalServer+Connection.swift`.

import FlowEngine
import FlowStore
import Foundation
import Network
import os

/// One `NWListener` on loopback only, one request per connection (`Connection: close`), at most
/// ``ApprovalServerConfiguration/maxConnections`` at once, the webhook's caps, 120 requests a minute over the port and
/// 10 on the health path. The runtime runs it only while an enabled Slack, Discord or Teams channel exists. Each
/// channel path is dispatched to the ``ApprovalInboundHandler`` of its kind when ``contextProvider`` has an enabled
/// channel of that kind, else `404`. Log lines carry the path, the status and milliseconds only.
public actor ApprovalServer {
    static let logger = Logger(subsystem: "sereno.services", category: "approvals")

    /// The paths, exactly (ADR 0040 §5).
    static let healthPath = "/approvals/health"
    static let channelPaths: [String: ApprovalChannelRecord.Kind] = [
        "/approvals/slack": .slack, "/approvals/discord": .discord, "/approvals/teams": .teams,
    ]

    nonisolated var configuration: ApprovalServerConfiguration {
        configurationLock.withLock { $0 }
    }

    private nonisolated let configurationLock: OSAllocatedUnfairLock<ApprovalServerConfiguration>
    let clock: any SchedulerClock
    let handlers: [ApprovalChannelRecord.Kind: any ApprovalInboundHandler]
    /// The context for a kind's request, or `nil` when no enabled channel of that kind exists (`404`).
    let contextProvider: @Sendable (ApprovalChannelRecord.Kind) async -> ApprovalInboundContext?
    /// Receives each console line (`approvals: /approvals/slack 200 4`, `approvals: refused 404`).
    let log: @Sendable (String) -> Void
    let onChange: @Sendable () -> Void
    let queue = DispatchQueue(label: "sereno.services.approvals")

    public private(set) var state: ApprovalServerState = .off
    private var listener: NWListener?
    private var generation = 0
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var closing: Set<Int> = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var connections: [Int: Task<Void, Never>] = [:]
    private var nextConnectionID = 0
    private var overall: ApprovalRateWindow
    private var health: ApprovalRateWindow
    /// Reachability nonces this process sent and is waiting for (ADR 0040 §6), and the ones that came back.
    private var expectedNonces: Set<String> = []
    private var receivedNonces: Set<String> = []

    public init(
        configuration: ApprovalServerConfiguration,
        clock: any SchedulerClock,
        handlers: [any ApprovalInboundHandler],
        log: @escaping @Sendable (String) -> Void = ApprovalsLog.osLog,
        onChange: @escaping @Sendable () -> Void = {},
        contextProvider: @escaping @Sendable (ApprovalChannelRecord.Kind) async -> ApprovalInboundContext?
    ) {
        configurationLock = OSAllocatedUnfairLock(initialState: configuration)
        self.clock = clock
        self.handlers = Dictionary(handlers.map { ($0.kind, $0) }, uniquingKeysWith: { _, last in last })
        self.contextProvider = contextProvider
        self.log = log
        self.onChange = onChange
        overall = ApprovalRateWindow(limit: configuration.requestsPerMinute)
        health = ApprovalRateWindow(limit: configuration.healthRequestsPerMinute)
    }

    // MARK: - Lifecycle

    /// Starts the listener and returns once it is listening or has failed; does nothing when already up.
    public func start() async {
        await waitForClosedListeners()
        if listener == nil {
            startListener()
        }
        guard listener != nil, state.port == nil else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    /// Stops the listener and closes every open connection.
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
        let changed = state != .off
        state = .off
        resumeStartWaiters()
        if changed {
            log("approvals: listener off")
            onChange()
        }
    }

    /// Stops, swaps the configuration (the port), and starts again when it was up.
    public func reconfigure(_ new: ApprovalServerConfiguration) async {
        let wasUp = listener != nil
        stop()
        configurationLock.withLock { $0 = new }
        overall = ApprovalRateWindow(limit: new.requestsPerMinute)
        health = ApprovalRateWindow(limit: new.healthRequestsPerMinute)
        if wasUp {
            await start()
        }
    }

    private func startListener() {
        generation += 1
        let generation = generation
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        let port = NWEndpoint.Port(rawValue: configuration.port) ?? .any
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            setFailed(error.localizedDescription)
            return
        }
        // `newConnectionLimit` stays infinite: a finite value is a budget never refilled (the webhook's lesson).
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

    private func setFailed(_ message: String) {
        state = .failed(message)
        log("approvals: listener failed")
        onChange()
    }

    private func listenerChanged(_ event: ListenerEvent, generation: Int) {
        if case .cancelled = event {
            closing.remove(generation)
            resumeCloseWaitersIfDone()
        }
        guard generation == self.generation, let listener else { return }
        switch event {
        case .ready:
            let port = listener.port?.rawValue ?? configuration.port
            state = .listening(port: port)
            log("approvals: listening on 127.0.0.1:\(port)")
            onChange()
        case let .failed(message):
            listener.cancel()
            self.listener = nil
            self.generation += 1
            setFailed(message)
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
        guard generation == self.generation, state.port != nil else {
            connection.cancel()
            return
        }
        let open = connections.count
        guard open < configuration.maxConnections else {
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

    /// Counts one request in the port's window.
    func admitRequest() async -> Bool {
        let now = await clock.now
        return overall.admit(at: now)
    }

    /// Counts one request in the health path's window.
    func admitHealth() async -> Bool {
        let now = await clock.now
        return health.admit(at: now)
    }

    // MARK: - Reachability nonces (ADR 0040 §6)

    /// Registers a nonce this process is about to send through the public URL.
    func expect(nonce: String) {
        expectedNonces.insert(nonce)
    }

    /// A health request arrived carrying `nonce`; only an expected nonce is remembered.
    func received(nonce: String) {
        guard expectedNonces.contains(nonce) else { return }
        receivedNonces.insert(nonce)
    }

    /// Whether `nonce` came back; forgets it either way.
    func consume(nonce: String) -> Bool {
        expectedNonces.remove(nonce)
        return receivedNonces.remove(nonce) != nil
    }
}
