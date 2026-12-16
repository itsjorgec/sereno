// WebhookServer+Connection — serving one connection: read, route, authenticate, fire, answer (PRD §7.1 T3,
// ADR 0020, ADR 0026 §3), with the response standard of ADR 0046 §10 and the test listener's tap (ADR 0046 §1).

import FlowEngine
import Foundation
import Network

extension WebhookServer {
    /// How reading the request ended.
    enum ReadResult: Sendable, Hashable {
        case request(HTTPRequest)
        /// The parser refused the request; `head` is what could be read of it (for the test listener only).
        case rejected(HTTPStatus, head: HTTPRequestHead?)
        /// Nothing (or not a whole request) arrived before the read timeout, or the peer went away.
        case closed
    }

    /// What the test listener is told about an answered request (ADR 0046 §4).
    struct Answered: Sendable {
        var status: Int
        var verdict: WebhookCaptureVerdict
        /// Whether a trigger (real or test route) owns the path; an unowned one counts as an "other path".
        var owned: Bool = true
        var event: JSONValue?
        var captureID = UUID()
    }

    /// Who sent a request, for the log line and the test listener.
    struct Peer: Sendable {
        var address: String
        var isLoopback: Bool
        var receivedAt: Date
    }

    /// The route prefix every Webhook trigger path hangs off (PRD §7.1 T3 `/hooks/<path>`).
    static let hooksPrefix = "/hooks/"

    /// The credential name looked up for a path no trigger owns, so an unknown path costs the same secret-store
    /// round trip as a known one (a slug never starts with `-`, so no generated credential has this name).
    static let decoyCredentialName = "webhook.-unknown-path-"
    /// What a supplied secret is compared with when there is no real one: same length as a generated secret.
    static let decoySecret = WebhookEvent.generateSecret()

    /// The `detail` of a `400` for a body declared JSON that does not parse (ADR 0046 §10).
    static let invalidJSONDetail = "The body is not valid JSON."

    /// Serves the one request `connection` carries, answers it with `Connection: close`, and closes it.
    ///
    /// A LAN caller over ``WebhookServerConfiguration/rateLimitPerMinute`` still has its request read (within the
    /// usual caps and read timeout) so the `429` reaches it instead of a reset; nothing is routed or checked. Every
    /// request is counted before it is read, so malformed ones (`400`, `413`, `431`, `501`) use up the budget too
    /// and, once it is spent, are answered `429` like the rest.
    nonisolated func serve(_ connection: NWConnection) async {
        connection.start(queue: queue)
        defer { connection.cancel() }
        let endpoint = connection.endpoint
        let peer = await Peer(
            address: Self.address(of: endpoint),
            isLoopback: WebhookRateLimiter.isLoopback(endpoint),
            receivedAt: clock.now
        )
        var retryAfter: Int?
        if let remote = WebhookRateLimiter.key(
            for: endpoint,
            bindLAN: configuration.bindLAN,
            includingLoopback: limitsLoopback
        ) {
            retryAfter = await admit(remote, at: peer.receivedAt)
        }
        let limited = retryAfter.map { seconds in
            HTTPResponse.problem(.tooManyRequests, headers: [.init(name: "Retry-After", value: "\(seconds)")])
        }
        switch await readRequest(connection) {
        case .closed:
            return
        case let .rejected(status, head):
            // A malformed request counts against the limit like any other, and over it gets the same `429`.
            let response = limited ?? HTTPResponse.problem(status)
            await answer(connection, method: "-", path: "-", loopback: peer.isLoopback, response)
            if let head {
                await observe(head: head, body: Data(), peer: peer, Answered(
                    status: response.status.code,
                    verdict: limited == nil ? Self.parserVerdict(status) : .rateLimited
                ))
            }
        case let .request(request):
            if let limited {
                await answer(
                    connection, method: request.method, path: request.path, loopback: peer.isLoopback, limited,
                    isHead: request.method == "HEAD"
                )
                await observe(request, peer: peer, Answered(status: limited.status.code, verdict: .rateLimited))
            } else {
                await respond(to: request, on: connection, peer: peer)
            }
        }
    }

    /// Reads one request, giving up after ``WebhookServerConfiguration/readTimeout`` on the injected clock
    /// (ADR 0026 §3).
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
                return parser.hasReceivedBytes && !Task.isCancelled
                    ? .rejected(.badRequest, head: parser.partialHead) : .closed
            }
            switch parser.append(bytes) {
            case .needMore: continue
            case let .complete(request): return .request(request)
            case let .failed(status): return .rejected(status, head: parser.partialHead)
            }
        }
    }

    private nonisolated func respond(to request: HTTPRequest, on connection: NWConnection, peer: Peer) async {
        let path = request.path
        let route: WebhookRouteMatch? = if let key = Self.routeKey(of: path) {
            await match(path: key)
        } else {
            nil
        }
        let captureID = UUID()
        let finish: @Sendable (HTTPResponse, WebhookCaptureVerdict, JSONValue?) async
            -> Void = { response, verdict, event in
                await self.answer(
                    connection,
                    method: request.method,
                    path: path,
                    loopback: peer.isLoopback,
                    response,
                    isHead: request.method == "HEAD"
                )
                await self.observe(request, peer: peer, Answered(
                    status: response.status.code, verdict: verdict, owned: route != nil, event: event,
                    captureID: captureID
                ))
            }
        let query = WebhookEvent.query(request.rawQuery)
        let supplied = WebhookEvent.suppliedSecret(request, query: query)
        // The secret is checked before the method so neither `405` nor `404` tells a caller a path exists.
        switch await authenticate(supplied, credential: route?.credentialName) {
        case .ok: break
        case .storeFailed:
            return await finish(.problem(.internalServerError), .secretStoreFailed, nil)
        case .denied:
            return await finish(.problem(.unauthorized), supplied == nil ? .noSecret : .wrongSecret, nil)
        }
        guard let route else { return await finish(.problem(.unauthorized), .wrongSecret, nil) }
        if case let .live(live) = route {
            await onCredentialUsed?(live.credentialName)
        }
        guard route.methods.contains(where: { $0.rawValue == request.method }) else {
            let allow = route.methods.map(\.rawValue).joined(separator: ", ")
            return await finish(
                .problem(.methodNotAllowed, headers: [.init(name: "Allow", value: allow)]),
                .wrongMethod(allowed: route.methods),
                nil
            )
        }
        let event: JSONValue
        do {
            event = try await WebhookEvent.event(for: request, query: query, receivedAt: peer.receivedAt)
        } catch {
            return await finish(.problem(.badRequest, detail: Self.invalidJSONDetail), .invalidJSON, nil)
        }
        guard case let .live(live) = route else {
            // A test route (ADR 0046 §2): captured, answered at once, and nothing runs.
            return await finish(HTTPResponse(status: .ok, json: ["captured": true]), .captured, event)
        }
        await run(live, event: event, captureID: tapSink(for: path, owned: true) == nil ? nil : captureID) {
            await finish($0, $1, event)
        }
    }

    /// Fires the real trigger `live` and answers as its `respond_with` says.
    private nonisolated func run(
        _ live: WebhookRegistration,
        event: JSONValue,
        captureID: UUID?,
        finish: @escaping @Sendable (HTTPResponse, WebhookCaptureVerdict) async -> Void
    ) async {
        let fire = WebhookFire(
            flowID: live.flowID,
            actionID: live.actionID,
            slug: live.slug,
            respondWith: live.respondWith,
            event: event,
            captureID: captureID
        )
        switch live.respondWith {
        case .immediately:
            let outcome = await handler(fire)
            await finish(Self.response(for: outcome), Self.verdict(for: outcome))
        case .waitForResult:
            await waitForResult(fire) { response, outcome in
                await finish(response, outcome.map(Self.verdict(for:)) ?? .ran(runID: nil))
            }
        }
    }

    private enum Authentication {
        case ok
        case denied
        case storeFailed
    }

    /// Compares the supplied secret with the credential in constant time: missing, wrong, a credential that no
    /// longer exists, or no credential at all (`nil`: the path is unknown) is `401`; a secret store that fails is
    /// `500` (ADR 0020). Every case does one store lookup and one full-length comparison, so a remote caller sees
    /// the same answer after the same work whether or not the path exists.
    private nonisolated func authenticate(_ supplied: String?, credential: String?) async -> Authentication {
        let expected: String?
        do {
            expected = try await secrets.secret(named: credential ?? Self.decoyCredentialName)
        } catch {
            return .storeFailed
        }
        let matches = WebhookEvent.constantTimeEquals(
            Array((supplied ?? "").utf8),
            Array((expected ?? Self.decoySecret).utf8)
        )
        guard matches, credential != nil, supplied != nil, expected != nil else { return .denied }
        return .ok
    }

    /// Races the handler against ``WebhookServerConfiguration/waitTimeout``; answers as soon as either wins. On
    /// a timeout the handler's task is cancelled (the Run itself is not tied to it) and the caller gets `504`.
    private nonisolated func waitForResult(
        _ fire: WebhookFire,
        finish: @escaping @Sendable (HTTPResponse, WebhookOutcome?) async -> Void
    ) async {
        let timeout = configuration.waitTimeout
        let deadline = await clock.now.addingTimeInterval(timeout)
        let clock = clock
        let handler = handler
        await withTaskGroup(of: WebhookOutcome?.self) { group in
            group.addTask { await handler(fire) }
            group.addTask {
                try? await clock.sleep(until: deadline)
                return nil
            }
            let first = await group.next().flatMap(\.self)
            group.cancelAll()
            let response = first.map(Self.response(for:))
                ?? HTTPResponse.problem(.gatewayTimeout, detail: Self.timeoutDetail(timeout))
            // Answered inside the group: leaving it waits for a handler that may still be running.
            await finish(response, first)
        }
    }

    /// The `detail` of a `504` (ADR 0046 §10).
    static func timeoutDetail(_ seconds: TimeInterval) -> String {
        "The Flow did not finish within \(Int(seconds.rounded())) seconds."
    }

    static func response(for outcome: WebhookOutcome) -> HTTPResponse {
        switch outcome {
        case let .accepted(runID): HTTPResponse(status: .accepted, json: ["run_id": .string(runID)])
        case let .result(value): HTTPResponse(status: .ok, json: value ?? [:])
        case let .failed(message): HTTPResponse.problem(.internalServerError, detail: message)
        }
    }

    static func verdict(for outcome: WebhookOutcome) -> WebhookCaptureVerdict {
        switch outcome {
        case let .accepted(runID): .ran(runID: runID)
        case .result: .ran(runID: nil)
        case .failed: .runFailed(runID: nil)
        }
    }

    /// Writes `response`, closes the connection, and logs method, path, status and whether the caller is on
    /// loopback, never a header, the query or the body (ADR 0026 §3).
    private nonisolated func answer(
        _ connection: NWConnection,
        method: String,
        path: String,
        loopback: Bool,
        _ response: HTTPResponse,
        isHead: Bool = false
    ) async {
        await connection.sendFinal(HTTPResponseWriter.bytes(for: response, omitBody: isHead))
        connection.cancel()
        Self.logger.info(
            """
            \(method, privacy: .public) \(path, privacy: .public) \(response.status.code, privacy: .public) \
            loopback=\(loopback, privacy: .public)
            """
        )
    }

    // MARK: - Tap (ADR 0046 §1)

    private nonisolated func observe(_ request: HTTPRequest, peer: Peer, _ answered: Answered) async {
        let head = HTTPRequestHead(
            method: request.method, target: request.target, headers: request.headers,
            declaredBodyBytes: request.body.count
        )
        await observe(head: head, body: request.body, peer: peer, answered)
    }

    private nonisolated func observe(head: HTTPRequestHead, body: Data, peer: Peer, _ answered: Answered) async {
        guard let (kind, sink) = tapSink(for: head.path, owned: answered.owned) else { return }
        let observation = switch kind {
        case .otherPath:
            // Only the path and the time reach the listener for a path nothing uses (ADR 0046 §4).
            WebhookObservation(
                kind: kind, captureID: answered.captureID, receivedAt: peer.receivedAt, method: head.method,
                path: head.path, rawQuery: nil, headers: [], body: Data(), bodySize: 0, remoteAddress: "",
                isLoopback: peer.isLoopback, status: answered.status, verdict: answered.verdict, event: nil
            )
        case .watched:
            WebhookObservation(
                kind: kind, captureID: answered.captureID, receivedAt: peer.receivedAt, method: head.method,
                path: head.path, rawQuery: head.rawQuery, headers: head.headers, body: body,
                bodySize: body.isEmpty ? head.declaredBodyBytes ?? 0 : body.count,
                remoteAddress: peer.address, isLoopback: peer.isLoopback, status: answered.status,
                verdict: answered.verdict, event: answered.event
            )
        }
        await sink(observation)
    }

    /// The remote host as text (`192.168.1.20`, `::1`), without the port.
    static func address(of endpoint: NWEndpoint) -> String {
        guard case let .hostPort(host, _) = endpoint else { return "\(endpoint)" }
        return switch host {
        case let .ipv4(address): "\(address)"
        case let .ipv6(address): "\(address)"
        case let .name(name, _): name
        @unknown default: "\(host)"
        }
    }
}
