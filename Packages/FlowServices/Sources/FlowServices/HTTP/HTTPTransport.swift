// HTTPTransport — the seam between the HTTP Request executor and URLSession (ADR 0026 §1–§2).

import Foundation

/// Per-request options the executor derives from `HTTPRequestConfig` and the action (PRD §7.2 A1).
public struct HTTPTransportOptions: Sendable, Hashable {
    public var timeout: TimeInterval
    public var followRedirects: Bool
    /// Skip certificate validation for this request only (PRD §7.2 A1 `insecure_tls`, warned in the inspector).
    public var insecureTLS: Bool
    /// Response bodies above this size fail with `response_too_large` (ADR 0026 §2: 10 MB).
    public var maxResponseBytes: Int

    public init(
        timeout: TimeInterval,
        followRedirects: Bool = true,
        insecureTLS: Bool = false,
        maxResponseBytes: Int = HTTPTransportOptions.defaultMaxResponseBytes
    ) {
        self.timeout = timeout
        self.followRedirects = followRedirects
        self.insecureTLS = insecureTLS
        self.maxResponseBytes = maxResponseBytes
    }

    public static let defaultMaxResponseBytes = 10 * 1024 * 1024
}

/// What came back: status, headers (as received, case preserved) and the raw body.
public struct HTTPTransportResponse: Sendable, Hashable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
    public var duration: TimeInterval

    public init(status: Int, headers: [String: String], body: Data, duration: TimeInterval) {
        self.status = status
        self.headers = headers
        self.body = body
        self.duration = duration
    }
}

/// Transport failures the executor maps to action error codes (ADR 0026 §2).
public enum HTTPTransportError: Error, Sendable, Hashable {
    case timeout
    case responseTooLarge(bytes: Int)
    case tls(String)
    case connection(String)
}

/// Performs one already-rendered request. `URLSessionTransport` is production; `ScriptedTransport` answers
/// from a table in tests so the executor's rendering, placeholder handling and error mapping are exercised
/// without a network.
public protocol HTTPTransport: Sendable {
    func perform(_ request: URLRequest, options: HTTPTransportOptions) async throws -> HTTPTransportResponse
}

/// A transport that answers from a scripted table keyed by method and URL; unknown requests throw
/// `HTTPTransportError.connection`. It records every request it saw so tests can assert on rendered
/// headers and bodies.
public actor ScriptedTransport: HTTPTransport {
    public struct Key: Sendable, Hashable {
        public var method: String
        public var url: String

        public init(method: String, url: String) {
            self.method = method.uppercased()
            self.url = url
        }
    }

    public enum Answer: Sendable {
        case response(HTTPTransportResponse)
        case failure(HTTPTransportError)
    }

    private var answers: [Key: Answer]
    public private(set) var requests: [URLRequest] = []

    public init(_ answers: [Key: Answer] = [:]) {
        self.answers = answers
    }

    public func answer(_ key: Key, with answer: Answer) {
        answers[key] = answer
    }

    public func perform(_ request: URLRequest, options _: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        requests.append(request)
        let key = Key(method: request.httpMethod ?? "GET", url: request.url?.absoluteString ?? "")
        switch answers[key] {
        case let .response(response):
            return response
        case let .failure(error):
            throw error
        case nil:
            // Never echo the query: a resolved credential may be in it (ADR 0019).
            let redacted = key.url.split(separator: "?", maxSplits: 1).first.map(String.init) ?? key.url
            throw HTTPTransportError.connection("no scripted answer for \(key.method) \(redacted)")
        }
    }
}
