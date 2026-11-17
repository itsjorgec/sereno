// MCPServer — the MCP server's loopback HTTP listener (ADR 0039 §1): the `WebhookServer` lifecycle (start, stop,
// reconfigure, generation counter, connection cap, read timeout) over the shared HTTP parser and writer, answering
// `POST /mcp` through `MCPTransport`.

import FlowEngine
import Foundation
import Network
import os

/// One `NWListener` on `127.0.0.1` only (no LAN option, ADR 0039 §1), one request per connection
/// (`Connection: close`), at most ``MCPServerConfiguration/maxConnections`` at once. The token lives in memory
/// here; ``setToken(_:)`` swaps it, and the old value is refused from that moment (ADR 0039 §3). Logs carry the
/// tool name, the outcome, the duration and refused statuses only (ADR 0039 §5).
actor MCPServer {
    static let logger = Logger(subsystem: "sereno.services", category: "mcp")

    /// The listener's settings; replaced by ``reconfigure(_:)``. Behind a lock so the nonisolated connection code
    /// reads it without hopping onto the actor (the `WebhookServer` precedent).
    nonisolated var configuration: MCPServerConfiguration {
        configurationLock.withLock { $0 }
    }

    private nonisolated let configurationLock: OSAllocatedUnfairLock<MCPServerConfiguration>
    let clock: any SchedulerClock
    let mcp: MCPProtocol
    /// Receives each console line (`mcp: <tool> ok 3`, `mcp: refused 401`); the os log by default.
    let log: @Sendable (String) -> Void
    /// Called after the state or the call counters change, so the runtime can tell its observers.
    let onChange: @Sendable () -> Void
    let queue = DispatchQueue(label: "sereno.services.mcp")

    private(set) var state: MCPStatus.State = .off
    private var token: String?
    private var calls = 0
    private var lastTool: String?
    private var lastCallAt: Date?
    private var listener: NWListener?
    /// Bumped on every start and stop so callbacks from an older listener are ignored.
    private var generation = 0
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    /// Generations of cancelled listeners whose socket the system has not released yet.
    private var closing: Set<Int> = []
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var connections: [Int: Task<Void, Never>] = [:]
    private var nextConnectionID = 0

    init(
        configuration: MCPServerConfiguration,
        clock: any SchedulerClock,
        protocol mcp: MCPProtocol,
        log: @escaping @Sendable (String) -> Void = MCPServer.osLog,
        onChange: @escaping @Sendable () -> Void = {}
    ) {
        configurationLock = OSAllocatedUnfairLock(initialState: configuration)
        self.clock = clock
        self.mcp = mcp
        self.log = log
        self.onChange = onChange
    }

    /// Writes `line` to the `mcp` category; the line holds only tool names, outcomes, durations and statuses.
    static let osLog: @Sendable (String) -> Void = { line in
        logger.info("\(line, privacy: .public)")
    }

    /// The status for Settings, the console and diagnostics (ADR 0039 §5).
    var status: MCPStatus {
        MCPStatus(state: state, calls: calls, lastTool: lastTool, lastCallAt: lastCallAt)
    }

    /// Replaces the token in memory; every request read after this compares against the new value.
    func setToken(_ token: String?) {
        self.token = token
    }

    var currentToken: String? {
        token
    }

    // MARK: - Lifecycle

    /// Starts the listener and returns once it is listening or has failed; does nothing when already up.
    func start() async {
        await waitForClosedListeners()
        if listener == nil {
            startListener()
        }
        guard listener != nil, !isListening else { return }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    /// Stops the listener and closes every open connection.
    func stop() {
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
            log(MCPStatus.State.off.consoleLine)
            onChange()
        }
    }

    /// Stops, swaps the configuration and starts again when `new.enabled`; a port that cannot be bound shows in
    /// ``state`` as `.failed`.
    func reconfigure(_ new: MCPServerConfiguration) async {
        stop()
        configurationLock.withLock { $0 = new }
        if new.enabled {
            await start()
        }
    }

    /// Marks the server failed without a listener (the token could not be read or created).
    func fail(_ reason: String) {
        stop()
        state = .failed(reason)
        log(state.consoleLine)
        onChange()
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
        log(state.consoleLine)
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
            state = .listening(port: listener.port?.rawValue ?? configuration.port)
            log(state.consoleLine)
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
        guard generation == self.generation, case let .listening(port) = state else {
            connection.cancel()
            return
        }
        let open = connections.count
        guard open < configuration.maxConnections else {
            Self.logger.info("connection refused: \(open, privacy: .public) already open")
            connection.cancel()
            return
        }
        let id = nextConnectionID
        nextConnectionID += 1
        connections[id] = Task {
            await self.serve(connection, port: port)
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

    /// Counts one `tools/call` (ADR 0039 §5) and writes its console line.
    func recordCall(_ record: MCPToolCallRecord) async {
        calls += 1
        lastTool = record.tool
        lastCallAt = await clock.now
        log("mcp: \(record.tool) \(record.isError ? "error" : "ok") \(record.milliseconds)")
        onChange()
    }
}

// MARK: - Serving one connection

extension MCPServer {
    enum ReadResult: Sendable, Hashable {
        case request(HTTPRequest)
        case rejected(HTTPStatus)
        case closed
    }

    /// Serves the one request `connection` carries and closes it.
    nonisolated func serve(_ connection: NWConnection, port: UInt16) async {
        connection.start(queue: queue)
        defer { connection.cancel() }
        let outcome: MCPTransportOutcome
        switch await readRequest(connection) {
        case .closed:
            return
        case let .rejected(status):
            outcome = MCPTransportOutcome(response: HTTPResponse(status: status), refused: true)
        case let .request(request):
            // The token is read after the whole request arrived, so a rotation refuses the old value at once.
            outcome = await MCPTransport.respond(
                to: request, port: port, token: currentToken, protocol: mcp,
                onToolCall: { record in await self.recordCall(record) }
            )
        }
        if outcome.refused {
            log("mcp: refused \(outcome.response.status.code)")
        }
        await connection.sendFinal(HTTPResponseWriter.bytes(for: outcome.response))
        connection.cancel()
    }

    /// Reads one request, giving up after ``MCPServerConfiguration/readTimeout`` on the injected clock.
    nonisolated func readRequest(_ connection: NWConnection) async -> ReadResult {
        let deadline = await clock.now.addingTimeInterval(configuration.readTimeout)
        let clock = clock
        return await withTaskGroup(of: ReadResult.self) { group in
            group.addTask { await self.receiveRequest(connection) }
            group.addTask {
                try? await clock.sleep(until: deadline)
                return .closed
            }
            let first = await group.next() ?? .closed
            group.cancelAll()
            return first
        }
    }

    private nonisolated func receiveRequest(_ connection: NWConnection) async -> ReadResult {
        let configuration = configuration
        var parser = HTTPRequestParser(
            maxHeaderBytes: configuration.maxHeaderBytes,
            maxBodyBytes: configuration.maxBodyBytes,
            maxHeaderCount: configuration.maxHeaderCount
        )
        while true {
            guard case let .data(bytes) = await connection.receiveChunk() else {
                return parser.hasReceivedBytes && !Task.isCancelled ? .rejected(.badRequest) : .closed
            }
            switch parser.append(bytes) {
            case .needMore: continue
            case let .complete(request): return .request(request)
            case let .failed(status): return .rejected(status)
            }
        }
    }
}
