// WebhookServer+Connection — serving one connection: read, route, authenticate, fire, answer (PRD §7.1 T3,
// ADR 0020, ADR 0026 §3).

import FlowEngine
import Foundation
import Network

extension WebhookServer {
    /// How reading the request ended.
    enum ReadResult: Sendable, Hashable {
        case request(HTTPRequest)
        case rejected(HTTPStatus)
        /// Nothing (or not a whole request) arrived before the read timeout, or the peer went away.
        case closed
    }

    /// The route prefix every Webhook trigger path hangs off (PRD §7.1 T3 `/hooks/<path>`).
    static let hooksPrefix = "/hooks/"

    /// The credential name looked up for a path no trigger owns, so an unknown path costs the same secret-store
    /// round trip as a known one (a slug never starts with `-`, so no generated credential has this name).
    static let decoyCredentialName = "webhook.-unknown-path-"
    /// What a supplied secret is compared with when there is no real one: same length as a generated secret.
    static let decoySecret = WebhookEvent.generateSecret()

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
        let loopback = WebhookRateLimiter.isLoopback(endpoint)
        var admitted = true
        if let remote = WebhookRateLimiter.key(
            for: endpoint,
            bindLAN: configuration.bindLAN,
            includingLoopback: limitsLoopback
        ) {
            admitted = await admit(remote, at: clock.now)
        }
        let limited = HTTPResponse(status: .tooManyRequests, headers: [.init(name: "Retry-After", value: "60")])
        switch await readRequest(connection) {
        case .closed:
            return
        case .rejected where !admitted:
            // A malformed request counts against the limit like any other, and over it gets the same `429`.
            await answer(connection, method: "-", path: "-", loopback: loopback, limited)
        case let .rejected(status):
            await answer(connection, method: "-", path: "-", loopback: loopback, HTTPResponse(status: status))
        case let .request(request) where !admitted:
            await answer(
                connection,
                method: request.method,
                path: request.path,
                loopback: loopback,
                limited,
                isHead: request.method == "HEAD"
            )
        case let .request(request):
            await respond(to: request, on: connection, loopback: loopback)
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
                return parser.hasReceivedBytes && !Task.isCancelled ? .rejected(.badRequest) : .closed
            }
            switch parser.append(bytes) {
            case .needMore: continue
            case let .complete(request): return .request(request)
            case let .failed(status): return .rejected(status)
            }
        }
    }

    private nonisolated func respond(to request: HTTPRequest, on connection: NWConnection, loopback: Bool) async {
        let path = request.path
        let answer: @Sendable (HTTPResponse) async -> Void = { response in
            await self.answer(
                connection,
                method: request.method,
                path: path,
                loopback: loopback,
                response,
                isHead: request.method == "HEAD"
            )
        }
        let route: WebhookRegistration? = if path.hasPrefix(Self.hooksPrefix) {
            await self.route(path: String(path.dropFirst(Self.hooksPrefix.count)))
        } else {
            nil
        }
        let query = WebhookEvent.query(request.rawQuery)
        // The secret is checked before the method so neither `405` nor `404` tells a caller a path exists.
        switch await authenticate(
            WebhookEvent.suppliedSecret(request, query: query),
            credential: route?.credentialName
        ) {
        case .ok: break
        case let .denied(status): return await answer(HTTPResponse(status: status))
        }
        guard let route else { return await answer(HTTPResponse(status: .unauthorized)) }
        await onCredentialUsed?(route.credentialName)
        guard route.methods.contains(where: { $0.rawValue == request.method }) else {
            let allow = route.methods.map(\.rawValue).joined(separator: ", ")
            return await answer(HTTPResponse(status: .methodNotAllowed, headers: [.init(name: "Allow", value: allow)]))
        }
        let event: JSONValue
        do {
            event = try await WebhookEvent.event(for: request, query: query, receivedAt: clock.now)
        } catch {
            return await answer(HTTPResponse(status: .badRequest, json: ["error": "body is not valid JSON"]))
        }
        let fire = WebhookFire(
            flowID: route.flowID,
            actionID: route.actionID,
            slug: route.slug,
            respondWith: route.respondWith,
            event: event
        )
        switch route.respondWith {
        case .immediately: await answer(Self.response(for: handler(fire)))
        case .waitForResult: await waitForResult(fire, answer: answer)
        }
    }

    private enum Authentication {
        case ok
        case denied(HTTPStatus)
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
            return .denied(.internalServerError)
        }
        let matches = WebhookEvent.constantTimeEquals(
            Array((supplied ?? "").utf8),
            Array((expected ?? Self.decoySecret).utf8)
        )
        guard matches, credential != nil, supplied != nil, expected != nil else { return .denied(.unauthorized) }
        return .ok
    }

    /// Races the handler against ``WebhookServerConfiguration/waitTimeout``; answers as soon as either wins. On
    /// a timeout the handler's task is cancelled (the Run itself is not tied to it) and the caller gets `504`.
    private nonisolated func waitForResult(
        _ fire: WebhookFire,
        answer: @escaping @Sendable (HTTPResponse) async -> Void
    ) async {
        let deadline = await clock.now.addingTimeInterval(configuration.waitTimeout)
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
                ?? HTTPResponse(status: .gatewayTimeout, json: ["error": "timeout"])
            // Answered inside the group: leaving it waits for a handler that may still be running.
            await answer(response)
        }
    }

    static func response(for outcome: WebhookOutcome) -> HTTPResponse {
        switch outcome {
        case let .accepted(runID): HTTPResponse(status: .accepted, json: ["run_id": .string(runID)])
        case let .result(value): HTTPResponse(status: .ok, json: value ?? [:])
        case let .failed(message): HTTPResponse(status: .internalServerError, json: ["error": .string(message)])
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
}
