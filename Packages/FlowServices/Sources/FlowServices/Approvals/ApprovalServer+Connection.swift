// ApprovalServer+Connection — serving one connection: count, read, route, answer, log (ADR 0040 §5).

import FlowEngine
import FlowStore
import Foundation
import Network

extension ApprovalServer {
    enum ReadResult: Sendable, Hashable {
        case request(HTTPRequest)
        case rejected(HTTPStatus)
        case closed
    }

    /// Serves the one request `connection` carries and closes it. Every request counts against the port's window
    /// before it is read, so malformed ones use up the budget too; over it, every request is `429`.
    nonisolated func serve(_ connection: NWConnection) async {
        connection.start(queue: queue)
        defer { connection.cancel() }
        let started = ContinuousClock.now
        let admitted = await admitRequest()
        let request: HTTPRequest
        switch await readRequest(connection) {
        case .closed:
            return
        case let .rejected(status):
            await finish(connection, admitted ? HTTPResponse(status: status) : Self.limited, path: nil, since: started)
            return
        case let .request(read):
            request = read
        }
        guard admitted else {
            await finish(connection, Self.limited, path: nil, since: started)
            return
        }
        let routed = await route(request)
        await finish(connection, routed.response, path: routed.path, since: started)
        if let after = routed.after {
            // Not tied to the connection: a stop cancels connections, never a decision being recorded.
            Task { await after() }
        }
    }

    static let limited = HTTPResponse(status: .tooManyRequests, headers: [.init(name: "Retry-After", value: "60")])

    /// The response for one request, the path to log (`nil` for anything off the four paths) and the work to run
    /// after the response is sent.
    struct Routed: Sendable {
        var response: HTTPResponse
        var path: String?
        var after: (@Sendable () async -> Void)?

        init(_ response: HTTPResponse, _ path: String?, _ after: (@Sendable () async -> Void)? = nil) {
            self.response = response
            self.path = path
            self.after = after
        }
    }

    private nonisolated func route(_ request: HTTPRequest) async -> Routed {
        let path = request.path
        if path == Self.healthPath {
            guard request.method == "GET" else { return Routed(HTTPResponse(status: .notFound), nil) }
            guard await admitHealth() else { return Routed(Self.limited, path) }
            if let nonce = Self.checkNonce(in: request.rawQuery) {
                await received(nonce: nonce)
            }
            return Routed(HTTPResponse(status: .noContent), path)
        }
        guard let kind = Self.channelPaths[path], request.method == "POST", let handler = handlers[kind],
              let context = await contextProvider(kind)
        else { return Routed(HTTPResponse(status: .notFound), nil) }
        let inbound = ApprovalInboundRequest(
            method: request.method,
            path: path,
            query: request.rawQuery,
            headers: Dictionary(
                request.headers.map { ($0.name, $0.value) }, uniquingKeysWith: { $0 + ", " + $1 }
            ),
            body: request.body
        )
        let answer = await handler.handle(inbound, context: context)
        let response = HTTPResponse(status: HTTPStatus(code: answer.status), body: answer.body)
        return Routed(response, path, answer.afterResponse)
    }

    /// The `check` value of a health query when it is 32 hex digits (the nonce shape), else `nil`.
    static func checkNonce(in query: String?) -> String? {
        guard let query else { return nil }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] == "check" else { continue }
            let value = parts[1].lowercased()
            if value.utf8.count == 32, value.allSatisfy(\.isHexDigit) {
                return value
            }
        }
        return nil
    }

    private nonisolated func finish(
        _ connection: NWConnection, _ response: HTTPResponse, path: String?, since started: ContinuousClock.Instant
    ) async {
        await connection.sendFinal(HTTPResponseWriter.bytes(for: response))
        connection.cancel()
        let elapsed = ContinuousClock.now - started
        let millis = elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
        if let path {
            log("approvals: \(path) \(response.status.code) \(millis)")
        } else {
            log("approvals: refused \(response.status.code)")
        }
    }

    /// Reads one request, giving up after ``ApprovalServerConfiguration/readTimeout`` on the injected clock.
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

extension HTTPStatus {
    static let noContent = HTTPStatus(code: 204, reason: "No Content")

    /// A status for a handler's code, with the reason phrase for the ones the approvals handlers use.
    init(code: Int) {
        let reasons = [
            200: "OK", 202: "Accepted", 204: "No Content", 400: "Bad Request", 401: "Unauthorized",
            403: "Forbidden", 404: "Not Found", 413: "Content Too Large", 429: "Too Many Requests",
            500: "Internal Server Error", 503: "Service Unavailable",
        ]
        self.init(code: code, reason: reasons[code] ?? "Status")
    }
}
