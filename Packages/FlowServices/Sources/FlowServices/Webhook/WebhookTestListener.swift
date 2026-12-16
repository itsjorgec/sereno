// WebhookTestListener — the Webhook trigger's test listener (ADR 0046): sessions of ten minutes on one trigger's path,
// the last twenty requests to it with Sereno's answer and the true reason, masked, in memory only. Never stored, never
// logged beyond start/stop and a count, never in diagnostics or MCP.

import FlowEngine
import Foundation
import os

/// One per runtime, beside the ``WebhookServer`` it taps (ADR 0046 §1). It owns the sessions (at most one per path and
/// one per trigger), their captures and their update streams. A session of a Flow that is off or unsaved registers a
/// test route in the server; a session of an enabled Flow whose trigger owns the path only watches (§3).
actor WebhookTestListener {
    static let logger = Logger(subsystem: "sereno.services", category: "webhook-listen")
    /// Ten minutes from Listen, or from "Listen 10 more minutes" (ADR 0046 §5).
    static let sessionLength: TimeInterval = 600
    /// Captures kept per session, oldest dropped (ADR 0046 §5).
    static let maxCaptures = 20
    /// Run ids reported by the handler and not yet claimed by a capture (a connection that died before its
    /// observation leaves one behind); bounded.
    static let maxPendingRuns = 64

    private struct Entry {
        var session: WebhookListenSession
        var flowSlug: Slug
        /// The trigger as the open document holds it (its id and slug name the test route and the secret).
        var action: Action
        var config: WebhookConfig
        var credentialScope: String?
        var masker: WebhookCaptureMasker
        /// Newest first.
        var captures: [WebhookCapture] = []
        var otherPaths: WebhookOtherPaths?
        var subscribers: [UUID: AsyncStream<WebhookCaptureUpdate>.Continuation] = [:]
        var timer: Task<Void, Never>?
    }

    let server: WebhookServer
    let secrets: any SecretStore
    let clock: any SchedulerClock
    /// The display name of a Flow, for "“<Flow>” uses /hooks/<path>".
    let flowName: @Sendable (FlowID) async -> String
    private var entries: [WebhookListenSession.ID: Entry] = [:]
    private var pendingRuns: [UUID: String] = [:]
    private var tapAttached = false

    init(
        server: WebhookServer,
        secrets: any SecretStore,
        clock: any SchedulerClock,
        flowName: @escaping @Sendable (FlowID) async -> String
    ) {
        self.server = server
        self.secrets = secrets
        self.clock = clock
        self.flowName = flowName
    }

    // MARK: - Sessions

    /// Starts a session on `action` (a Webhook trigger as the open document holds it, saved or not). A session the
    /// same trigger already has is stopped first. Returns the session, `.refused` when nothing was armed.
    func start(
        flowID: FlowID,
        action: Action,
        flowSlug: Slug,
        credentialScope: String?
    ) async -> WebhookListenSession {
        attachTap()
        for (id, entry) in entries where entry.session.actionID == action.id {
            await stop(id, reason: .byUser)
        }
        let now = await clock.now
        var session = WebhookListenSession(
            id: UUID(),
            flowID: flowID,
            actionID: action.id,
            path: action.config["path"]?.stringValue ?? "",
            methods: [],
            credentialName: nil,
            secretIsGenerated: action.config["secret"]?.stringValue == nil,
            startedAt: now,
            expiresAt: now.addingTimeInterval(Self.sessionLength),
            bindsLoopbackOnly: !server.configuration.bindLAN,
            state: .listening(watching: false)
        )
        guard let config = WebhookConfig(config: action.config) else {
            session.state = .refused(.invalidConfig(WebhookConfig.issues(in: action.config)))
            return session
        }
        var entry = await Entry(
            session: session,
            flowSlug: flowSlug,
            action: action,
            config: config,
            credentialScope: credentialScope,
            masker: WebhookCaptureMasker(credentialValues: credentialValues())
        )
        if let problem = await arm(&entry) {
            entry.session.state = .refused(problem)
            return entry.session
        }
        if let raced = entries.values.first(where: { $0.session.path == entry.session.path }) {
            // Another session armed the same path while this one awaited the store.
            await server.removeTestRoute(actionID: action.id)
            let name = await flowName(raced.session.flowID)
            entry.session.state = .refused(.pathTaken(
                path: entry.session.path, flowID: raced.session.flowID, flowName: name
            ))
            return entry.session
        }
        entries[session.id] = entry
        armTimer(session.id)
        publishWatchedPaths()
        Self.logger.notice("listen started")
        return entry.session
    }

    /// Re-arms a session after an edit of Path, Methods or Secret, keeping its captures (ADR 0046 §3). A config that
    /// does not decode or a Path another Flow owns stops the session with that problem. `nil` for an unknown or
    /// stopped session.
    func update(
        _ id: WebhookListenSession.ID,
        action: Action,
        credentialScope: String?
    ) async -> WebhookListenSession? {
        guard var entry = entries[id] else { return nil }
        guard let config = WebhookConfig(config: action.config) else {
            return await stop(id, reason: .problem(.invalidConfig(WebhookConfig.issues(in: action.config))))
        }
        let unchanged = config.path == entry.config.path && config.methods == entry.config.methods
            && config.secret == entry.config.secret && credentialScope == entry.credentialScope
        guard !unchanged else { return entry.session }
        // The old test route is replaced by the new one in one step (never removed first), so the listener does
        // not stop and restart in between.
        entry.config = config
        entry.action = action
        entry.credentialScope = credentialScope
        entry.session.path = config.path
        entry.session.secretIsGenerated = config.secret == nil
        if let problem = await arm(&entry) {
            return await stop(id, reason: .problem(problem))
        }
        return commit(entry)
    }

    /// "Listen 10 more minutes": the clock restarts from now. `nil` for an unknown or stopped session.
    func extend(_ id: WebhookListenSession.ID) async -> WebhookListenSession? {
        guard var entry = entries[id] else { return nil }
        entry.session.expiresAt = await clock.now.addingTimeInterval(Self.sessionLength)
        let session = commit(entry)
        armTimer(id)
        return session
    }

    /// Ends a session: its test route goes, its subscribers get the stopped session and their streams end, and its
    /// captures are released. Returns the stopped session, `nil` when it was not running.
    @discardableResult
    func stop(_ id: WebhookListenSession.ID, reason: WebhookListenStop) async -> WebhookListenSession? {
        guard var entry = entries.removeValue(forKey: id) else { return nil }
        entry.timer?.cancel()
        entry.session.state = .stopped(reason)
        for continuation in entry.subscribers.values {
            continuation.yield(.session(entry.session))
            continuation.finish()
        }
        publishWatchedPaths()
        await server.removeTestRoute(actionID: entry.session.actionID)
        let reasonText = Self.describe(reason)
        let count = entry.captures.count
        Self.logger.notice("listen stopped (\(reasonText, privacy: .public)) captures=\(count, privacy: .public)")
        return entry.session
    }

    /// Ends every session of `flowID` (the Flow was deleted).
    func stop(flowID: FlowID, reason: WebhookListenStop) async {
        for (id, entry) in entries where entry.session.flowID == flowID {
            await stop(id, reason: reason)
        }
    }

    /// Ends every session (the runtime stops) and detaches from the server.
    func stopAll(reason: WebhookListenStop) async {
        for id in entries.keys {
            await stop(id, reason: reason)
        }
        server.setTapSink(nil)
        tapAttached = false
        pendingRuns = [:]
    }

    /// Follows the server's routes after any registration change (ADR 0046 §3): a Flow enabled while listening turns
    /// its session into a watcher, disabled turns it back into a test route, and another Flow enabled on the path
    /// stops the session. Also refreshes whether the server binds loopback only.
    func reconcile() async {
        for id in entries.keys {
            guard var entry = entries[id] else { continue }
            let before = entry.session
            entry.session.bindsLoopbackOnly = !server.configuration.bindLAN
            if let problem = await arm(&entry) {
                await stop(id, reason: .problem(problem))
            } else if entries[id] != nil, entry.session != before {
                commit(entry)
            }
        }
    }

    // MARK: - Reading

    /// The session's updates: first its state, the other-paths line and the captures held (oldest first), then
    /// every change. Ends when the session stops; an unknown session's stream ends at once.
    func updates(_ id: WebhookListenSession.ID) -> AsyncStream<WebhookCaptureUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: WebhookCaptureUpdate.self,
            bufferingPolicy: .bufferingNewest(Self.maxCaptures + 12)
        )
        guard let entry = entries[id] else {
            continuation.finish()
            return stream
        }
        continuation.yield(.session(entry.session))
        if let others = entry.otherPaths {
            continuation.yield(.otherPaths(others))
        }
        for capture in entry.captures.reversed() {
            continuation.yield(.capture(capture))
        }
        let key = UUID()
        entries[id]?.subscribers[key] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.unsubscribe(id, key) }
        }
        return stream
    }

    /// The session and what it holds now; `nil` for an unknown or stopped session.
    func snapshot(_ id: WebhookListenSession.ID) -> WebhookListenSnapshot? {
        entries[id].map { WebhookListenSnapshot(session: $0.session, captures: $0.captures, otherPaths: $0.otherPaths) }
    }

    /// The handler started run `runID` for the watched request `captureID` (ADR 0046 §3 "Open run").
    func noteRun(_ captureID: UUID, runID: String) {
        if pendingRuns.count >= Self.maxPendingRuns, let any = pendingRuns.keys.first {
            pendingRuns[any] = nil
        }
        pendingRuns[captureID] = runID
    }

    // MARK: - Observations

    func observe(_ observation: WebhookObservation) {
        let runID = pendingRuns.removeValue(forKey: observation.captureID)
        switch observation.kind {
        case .otherPath:
            for (id, entry) in entries where entry.session.isListening {
                let others = WebhookOtherPaths(
                    count: (entry.otherPaths?.count ?? 0) + 1,
                    lastPath: observation.path,
                    lastAt: observation.receivedAt
                )
                entries[id]?.otherPaths = others
                yield(.otherPaths(others), to: id)
            }
        case let .watched(route):
            guard let (id, entry) = entries
                .first(where: { $0.value.session.path == route && $0.value.session.isListening })
            else { return }
            let capture = Self.capture(observation, runID: runID, masker: entry.masker)
            entries[id]?.captures.insert(capture, at: 0)
            if let count = entries[id]?.captures.count, count > Self.maxCaptures {
                entries[id]?.captures.removeLast(count - Self.maxCaptures)
            }
            yield(.capture(capture), to: id)
        }
    }

    // MARK: - Private

    private func attachTap() {
        guard !tapAttached else { return }
        tapAttached = true
        server.setTapSink { [weak self] observation in
            await self?.observe(observation)
        }
    }

    /// Arms `entry` against the server's routes as they are now: watching when its own trigger is registered, a
    /// test route when nothing owns the path, else the problem.
    private func arm(_ entry: inout Entry) async -> WebhookListenProblem? {
        let actionID = entry.session.actionID
        let path = entry.config.path
        switch await server.match(path: path) {
        case let .live(route) where route.actionID == actionID:
            // A shadow test route under the real one: when the Flow is turned off the session goes on with it at
            // once and the listener never stops in between. A failure here only loses that convenience.
            _ = try? await server.registerTestRoute(
                flowID: entry.session.flowID, action: entry.action, flowSlug: entry.flowSlug,
                config: entry.config, credentialScope: entry.credentialScope
            )
            entry.session.state = .listening(watching: true)
            entry.session.methods = route.methods
            entry.session.credentialName = route.credentialName
            return nil
        case let .live(route):
            return await .pathTaken(path: path, flowID: route.flowID, flowName: flowName(route.flowID))
        case let .test(route) where route.actionID != actionID:
            return await .pathTaken(path: path, flowID: route.flowID, flowName: flowName(route.flowID))
        case .test, nil:
            do {
                let credential = try await server.registerTestRoute(
                    flowID: entry.session.flowID,
                    action: entry.action,
                    flowSlug: entry.flowSlug,
                    config: entry.config,
                    credentialScope: entry.credentialScope
                )
                entry.session.state = .listening(watching: false)
                entry.session.methods = entry.config.methods
                entry.session.credentialName = credential
                return nil
            } catch {
                return await problem(for: error, path: path)
            }
        }
    }

    private func problem(for error: WebhookRegistrationError, path: String) async -> WebhookListenProblem {
        switch error {
        case let .invalidConfig(issues):
            return .invalidConfig(issues)
        case let .secretStoreFailed(credential):
            return .secretStoreFailed(credential: credential)
        case .duplicatePath:
            let owner: FlowID? = switch await server.match(path: path) {
            case let .live(route): route.flowID
            case let .test(route): route.flowID
            case nil: nil
            }
            guard let owner else { return .pathTaken(path: path, flowID: FlowID(), flowName: "") }
            return await .pathTaken(path: path, flowID: owner, flowName: flowName(owner))
        }
    }

    @discardableResult
    private func commit(_ entry: Entry) -> WebhookListenSession {
        let id = entry.session.id
        guard entries[id] != nil else { return entry.session }
        let subscribers = entries[id]?.subscribers ?? [:]
        var updated = entry
        updated.subscribers = subscribers
        updated.captures = entries[id]?.captures ?? []
        updated.otherPaths = entries[id]?.otherPaths
        updated.timer = entries[id]?.timer
        entries[id] = updated
        yield(.session(updated.session), to: id)
        publishWatchedPaths()
        return updated.session
    }

    private func armTimer(_ id: WebhookListenSession.ID) {
        guard let deadline = entries[id]?.session.expiresAt else { return }
        entries[id]?.timer?.cancel()
        let clock = clock
        entries[id]?.timer = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            await self?.expire(id, deadline: deadline)
        }
    }

    private func expire(_ id: WebhookListenSession.ID, deadline: Date) async {
        guard entries[id]?.session.expiresAt == deadline else { return }
        await stop(id, reason: .expired)
    }

    private func unsubscribe(_ id: WebhookListenSession.ID, _ key: UUID) {
        entries[id]?.subscribers[key] = nil
    }

    private func yield(_ update: WebhookCaptureUpdate, to id: WebhookListenSession.ID) {
        guard let subscribers = entries[id]?.subscribers else { return }
        for continuation in subscribers.values {
            continuation.yield(update)
        }
    }

    private func publishWatchedPaths() {
        server.setWatchedPaths(Set(entries.values.filter(\.session.isListening).map(\.session.path)))
    }

    /// Every stored credential value, read once at Listen for masking (ADR 0046 §6); a store that fails masks by
    /// the name rules only.
    private func credentialValues() async -> [String] {
        guard let names = try? await secrets.names() else { return [] }
        var values: [String] = []
        for name in names {
            if let value = try? await secrets.secret(named: name) {
                values.append(value)
            }
        }
        return values
    }

    static func capture(
        _ observation: WebhookObservation,
        runID: String?,
        masker: WebhookCaptureMasker
    ) -> WebhookCapture {
        let request = HTTPRequest(
            method: observation.method,
            target: observation.path + (observation.rawQuery.map { "?\($0)" } ?? ""),
            headers: observation.headers,
            body: observation.body
        )
        var headers: [String: String] = [:]
        for field in observation.headers where headers[field.name] == nil {
            headers[field.name] = request.header(field.name)
        }
        let body: JSONValue = (try? WebhookEvent.body(of: request))
            ?? String(data: observation.body, encoding: .utf8).map(JSONValue.string) ?? ""
        let verdict: WebhookCaptureVerdict = switch observation.verdict {
        case .ran(nil): .ran(runID: runID)
        case .runFailed(nil): .runFailed(runID: runID)
        default: observation.verdict
        }
        return WebhookCapture(
            id: observation.captureID,
            receivedAt: observation.receivedAt,
            method: observation.method,
            path: observation.path,
            remoteAddress: observation.remoteAddress,
            isLoopback: observation.isLoopback,
            bodySize: observation.bodySize,
            status: observation.status,
            verdict: verdict,
            headers: masker.headers(headers),
            query: masker.query(WebhookEvent.query(observation.rawQuery)),
            body: masker.json(body),
            event: observation.event.map(masker.event)
        )
    }

    private static func describe(_ reason: WebhookListenStop) -> String {
        switch reason {
        case .byUser: "stopped"
        case .expired: "expired"
        case .flowDeleted: "flow deleted"
        case .runtimeStopped: "runtime stopped"
        case .problem(.pathTaken): "path taken"
        case .problem(.invalidConfig): "invalid config"
        case .problem(.secretStoreFailed): "secret store failed"
        case .problem(.notRunning): "not running"
        }
    }
}
