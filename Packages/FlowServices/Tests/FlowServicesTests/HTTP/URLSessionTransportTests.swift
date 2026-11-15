// URLSessionTransportTests — the production transport against a real loopback `NWListener` (ADR 0026 §1–§2):
// redirects followed or returned, the response cap from Content-Length and while streaming, and a refused
// connection.

import FlowEngine
import FlowServices
import Foundation
import Network
import Synchronization
import Testing

@Suite("URLSessionTransport on loopback (ADR 0026 §2)")
struct URLSessionTransportTests {
    @Test("GET, redirects followed or returned, the cap, a timeout, refused and non-HTTP, the executor end to end")
    func loopback() async throws {
        let server: LoopbackServer
        do {
            server = try await LoopbackServer.start()
        } catch {
            withKnownIssue("Loopback listener could not bind; the real-network test is skipped") {
                Issue.record(error)
            }
            return
        }
        defer { server.stop() }
        let transport = URLSessionTransport()
        let options = HTTPTransportOptions(timeout: 2)

        let json = try await transport.perform(server.request("/json"), options: options)
        #expect(json.status == 200)
        #expect(json.headers["Content-Type"] == "application/json")
        #expect(String(bytes: json.body, encoding: .utf8) == #"{"ok":true}"#)
        #expect(json.duration >= 0)

        let followed = try await transport.perform(server.request("/redirect"), options: options)
        #expect(followed.status == 200)
        var noFollow = options
        noFollow.followRedirects = false
        let redirect = try await transport.perform(server.request("/redirect"), options: noFollow)
        #expect(redirect.status == 302)
        #expect(redirect.headers["Location"] == "/json")

        var capped = options
        capped.maxResponseBytes = 100
        for path in ["/big", "/stream"] {
            let error = await #expect(throws: HTTPTransportError.self, "\(path) exceeds the cap") {
                try await transport.perform(server.request(path), options: capped)
            }
            guard case let .responseTooLarge(bytes)? = error else {
                Issue.record("expected responseTooLarge for \(path), got \(String(describing: error))")
                continue
            }
            #expect(bytes > 100)
        }
        let small = try await transport.perform(server.request("/stream"), options: options)
        #expect(small.body.count == LoopbackServer.bigSize)

        var short = options
        short.timeout = 0.3
        await #expect(throws: HTTPTransportError.timeout) {
            try await transport.perform(server.request("/hang"), options: short)
        }

        var insecure = options
        insecure.insecureTLS = true
        #expect(try await transport.perform(server.request("/json"), options: insecure).status == 200)

        let hanging = Task { try await transport.perform(server.request("/hang"), options: options) }
        try await Task.sleep(for: .milliseconds(50))
        hanging.cancel()
        await #expect(throws: CancellationError.self) { try await value(of: hanging, "the cancelled /hang request") }

        try await executorEndToEnd(transport, server)
        try await refused(transport)
    }

    @Test("A redirect to another port or host is returned, not followed, so a custom header never reaches it")
    func crossOriginRedirect() async throws {
        let first: LoopbackServer
        let second: LoopbackServer
        do {
            first = try await LoopbackServer.start()
            second = try await LoopbackServer.start()
        } catch {
            withKnownIssue("Loopback listener could not bind; the real-network test is skipped") {
                Issue.record(error)
            }
            return
        }
        defer {
            first.stop()
            second.stop()
        }
        let transport = URLSessionTransport()
        let options = HTTPTransportOptions(timeout: 2)
        func request(_ path: String) -> URLRequest {
            var request = first.request(path)
            request.setValue("k-secret", forHTTPHeaderField: "X-Api-Key")
            return request
        }

        let away = try await transport.perform(request("/away/\(second.port)"), options: options)
        #expect(away.status == 302)
        #expect(away.headers["Location"] == "http://127.0.0.1:\(second.port)/json")
        #expect(second.log.heads.isEmpty, "the other port received nothing, so not the header")

        let otherHost = try await transport.perform(request("/away-host/\(first.port)"), options: options)
        #expect(otherHost.status == 302)
        #expect(first.log.heads.count == 2, "the localhost spelling of the same port was not requested")

        let same = try await transport.perform(request("/again/\(first.port)"), options: options)
        #expect(same.status == 200)
        #expect(String(bytes: same.body, encoding: .utf8) == #"{"ok":true}"#)
        let last = try #require(first.log.heads.last).lowercased()
        #expect(last.hasPrefix("get /json "))
        #expect(last.contains("x-api-key: k-secret"), "a same-origin redirect is followed with the headers")
    }

    private func executorEndToEnd(_ transport: URLSessionTransport, _ server: LoopbackServer) async throws {
        let executor = HTTPRequestExecutor(transport: transport, secrets: InMemorySecretStore())
        let url = try #require(server.request("/json").url?.absoluteString)
        let result = try await executor.execute(HTTPFixture.input(["url": .string(url)], timeout: 2))
        #expect(result.output["status"] == 200)
        #expect(result.output["body"] == ["ok": true])
    }

    private func refused(_ transport: URLSessionTransport) async throws {
        var closed = URLComponents()
        closed.scheme = "http"
        closed.host = "127.0.0.1"
        closed.port = 1
        try await expectConnectionFailure(transport, URLRequest(url: #require(closed.url)))
        // A non-HTTP response (a file URL) and a loader's raw POSIX error (a directory) are connection failures.
        let file = FileManager.default.temporaryDirectory.appending(path: "sereno-transport-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await expectConnectionFailure(transport, URLRequest(url: file))
        await expectConnectionFailure(transport, URLRequest(url: FileManager.default.temporaryDirectory))
    }

    private func expectConnectionFailure(_ transport: URLSessionTransport, _ request: URLRequest) async {
        do {
            _ = try await transport.perform(request, options: HTTPTransportOptions(timeout: 1))
            Issue.record("expected a connection failure")
        } catch let error as HTTPTransportError {
            if case .connection = error {} else {
                Issue.record("expected .connection, got \(error)")
            }
        } catch {
            Issue.record("expected HTTPTransportError, got \(error)")
        }
    }
}

/// The request heads a `LoopbackServer` received, in arrival order.
final class RequestLog: Sendable {
    private let storage = Mutex<[String]>([])

    var heads: [String] {
        storage.withLock { $0 }
    }

    func append(_ head: String) {
        storage.withLock { $0.append(head) }
    }
}

/// A one-request-per-connection HTTP/1.1 responder on `127.0.0.1:<ephemeral>`.
final class LoopbackServer: Sendable {
    static let bigSize = 2000

    let port: UInt16
    let log: RequestLog
    private let listener: NWListener

    private init(listener: NWListener, port: UInt16, log: RequestLog) {
        self.listener = listener
        self.port = port
        self.log = log
    }

    static func start() async throws -> LoopbackServer {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let log = RequestLog()
        let (states, continuation) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.newConnectionHandler = { serve($0, log: log) }
        listener.start(queue: .global())
        for await state in states {
            switch state {
            case .ready:
                continuation.finish()
                guard let port = listener.port?.rawValue else { break }
                return LoopbackServer(listener: listener, port: port, log: log)
            case let .failed(error), let .waiting(error):
                listener.cancel()
                throw error
            default:
                continue
            }
        }
        listener.cancel()
        throw NWError.posix(.EADDRNOTAVAIL)
    }

    func request(_ path: String) -> URLRequest {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = path
        return URLRequest(url: components.url ?? URL(filePath: "/"))
    }

    func stop() {
        listener.cancel()
    }

    private static func serve(_ connection: NWConnection, log: RequestLog) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
            let head = data.flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
            log.append(head)
            let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            guard path != "/hang" else { return }
            connection.send(content: response(for: path), completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    private static func response(for path: String) -> Data {
        let big = String(repeating: "x", count: bigSize)
        var lines = ["Connection: close"]
        var body = ""
        switch path {
        case "/json":
            lines = ["HTTP/1.1 200 OK", "Content-Type: application/json"] + lines
            body = #"{"ok":true}"#
        case "/redirect":
            lines = ["HTTP/1.1 302 Found", "Location: /json"] + lines
        case _ where path.hasPrefix("/away/"):
            // To another port on the same host: `/away/<port>`.
            lines = ["HTTP/1.1 302 Found", "Location: http://127.0.0.1:\(path.dropFirst(6))/json"] + lines
        case _ where path.hasPrefix("/away-host/"):
            // To the same port under another host name: `/away-host/<own port>`.
            lines = ["HTTP/1.1 302 Found", "Location: http://localhost:\(path.dropFirst(11))/json"] + lines
        case _ where path.hasPrefix("/again/"):
            // To this same origin, spelled as an absolute URL: `/again/<own port>`.
            lines = ["HTTP/1.1 302 Found", "Location: http://127.0.0.1:\(path.dropFirst(7))/json"] + lines
        case "/big", "/stream":
            lines = ["HTTP/1.1 200 OK", "Content-Type: text/plain"] + lines
            body = big
        default:
            lines = ["HTTP/1.1 404 Not Found"] + lines
        }
        if path != "/stream" {
            lines.append("Content-Length: \(body.utf8.count)")
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }
}
