// URLSessionTransport — the production `HTTPTransport` (PRD §7.2 A1, ADR 0026 §2, ADR 0019).

import Foundation

/// Performs HTTP Request actions over `URLSession` (ADR 0026 §2).
///
/// - Sessions are ephemeral: no cookie store, no URL cache, no credential storage, so nothing a request sends
///   or receives outlives it on disk (ADR 0019).
/// - `followRedirects: false` returns the 3xx response itself, and so does a redirect to another scheme, host
///   or port even when following (custom headers would travel with it); `insecureTLS` accepts the server trust for that
///   task only, through a per-task delegate, on a session that strict requests never share — so a connection
///   whose certificate was not validated is never reused for a request that asked for validation.
/// - `timeout` is `URLRequest.timeoutInterval`; the runner's `timeout_seconds` bounds the whole attempt.
/// - The body is streamed and the task cancelled as soon as it exceeds `maxResponseBytes`
///   (`responseTooLarge`); a `Content-Length` above the cap fails before any byte is read.
public final class URLSessionTransport: HTTPTransport, Sendable {
    private let session: URLSession
    private let insecureSession: URLSession

    public init() {
        session = URLSession(configuration: Self.configuration())
        insecureSession = URLSession(configuration: Self.configuration())
    }

    deinit {
        session.invalidateAndCancel()
        insecureSession.invalidateAndCancel()
    }

    public func perform(_ request: URLRequest, options: HTTPTransportOptions) async throws -> HTTPTransportResponse {
        var request = request
        request.timeoutInterval = options.timeout
        let delegate = TaskDelegate(followRedirects: options.followRedirects, insecureTLS: options.insecureTLS)
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let (bytes, response) = try await (options.insecureTLS ? insecureSession : session)
                .bytes(for: request, delegate: delegate)
            guard let http = response as? HTTPURLResponse else {
                bytes.task.cancel()
                throw HTTPTransportError.connection("The server's response is not HTTP.")
            }
            let body = try await Self.collect(
                bytes,
                expected: http.expectedContentLength,
                cap: options.maxResponseBytes
            )
            let elapsed = clock.now - start
            return HTTPTransportResponse(
                status: http.statusCode,
                headers: Self.headers(of: http),
                body: body,
                duration: elapsed / .seconds(1)
            )
        } catch let error as HTTPTransportError {
            throw error
        } catch let error as URLError {
            throw try Self.transportError(for: error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // POSIX and stream errors surface unwrapped from some loaders; they are still failed connections.
            throw HTTPTransportError.connection(error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return configuration
    }

    private static func collect(_ bytes: URLSession.AsyncBytes, expected: Int64, cap: Int) async throws -> Data {
        if expected > Int64(cap) {
            bytes.task.cancel()
            throw HTTPTransportError.responseTooLarge(bytes: Int(expected))
        }
        var body = Data()
        if expected > 0 {
            body.reserveCapacity(Int(expected))
        }
        for try await byte in bytes {
            body.append(byte)
            if body.count > cap {
                bytes.task.cancel()
                throw HTTPTransportError.responseTooLarge(bytes: body.count)
            }
        }
        return body
    }

    private static func headers(of response: HTTPURLResponse) -> [String: String] {
        var headers: [String: String] = [:]
        for (name, value) in response.allHeaderFields {
            if let name = name as? String {
                headers[name] = value as? String ?? String(describing: value)
            }
        }
        return headers
    }

    private static let tlsCodes: Set<URLError.Code> = [
        .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
        .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected,
        .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection,
    ]

    /// `URLError` → `HTTPTransportError`; a cancellation of the calling task stays a `CancellationError` so
    /// the runner records `cancelled` or `timeout` itself (ADR 0023 §3).
    private static func transportError(for error: URLError) throws -> HTTPTransportError {
        let detail = "\(error.localizedDescription) (URLError \(error.code.rawValue))"
        switch error.code {
        case .timedOut:
            return .timeout
        case .cancelled where Task.isCancelled:
            throw CancellationError()
        case _ where tlsCodes.contains(error.code):
            return .tls(detail)
        default:
            return .connection(detail)
        }
    }
}

/// Per-task redirect and trust policy. Immutable, so it is `Sendable` without locks.
private final class TaskDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let followRedirects: Bool
    let insecureTLS: Bool

    init(followRedirects: Bool, insecureTLS: Bool) {
        self.followRedirects = followRedirects
        self.insecureTLS = insecureTLS
    }

    /// Follows a redirect only when asked to and only within the original request's origin. CFNetwork carries
    /// every custom header (`X-Api-Key: <secret>`) to whatever the `Location` names, dropping only
    /// `Authorization`, so a redirect to another scheme, host or port is not followed: the 3xx itself is the
    /// response (ADR 0026 §2, 2026-11-15 note).
    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard followRedirects, Self.sameOrigin(task.originalRequest?.url, request.url) else { return nil }
        return request
    }

    /// Scheme, host and port all equal, the port defaulting by scheme (80 for http, 443 for https).
    static func sameOrigin(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let lhs, let rhs,
              let lhsScheme = lhs.scheme?.lowercased(), let rhsScheme = rhs.scheme?.lowercased(),
              let lhsHost = lhs.host()?.lowercased(), let rhsHost = rhs.host()?.lowercased()
        else { return false }
        func port(_ url: URL, _ scheme: String) -> Int? {
            url.port ?? ["http": 80, "https": 443][scheme]
        }
        return lhsScheme == rhsScheme && lhsHost == rhsHost && port(lhs, lhsScheme) == port(rhs, rhsScheme)
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard insecureTLS,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}
