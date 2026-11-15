// HTTPRequestExecutor — A1 HTTP Request (PRD §7.2 A1, ADR 0026 §2, ADR 0019, ADR 0023 §2–§3).

import FlowEngine
import Foundation
import os

/// Calls an HTTP endpoint and emits `{ status, headers, body, duration_ms }` (PRD §7.2 A1).
///
/// Per execution: decode `HTTPRequestConfig` (`invalid_config`), render `url`, `headers`, `query` and `body`
/// with the run context, refuse a `$credential:` placeholder anywhere but a header value, a query value or a
/// body string (`credential_misuse`), resolve the allowed ones through `SecretStore` at send time only
/// (`credential_unknown`), perform the request on the injected `HTTPTransport` and map its failures.
/// Non-2xx is not an error unless `fail_on_status` matches (`http_status`). No header value, query value or
/// body — request or response — ever reaches a log line or an error message (ADR 0019, ADR 0022 §7).
public struct HTTPRequestExecutor: ActionExecutor {
    /// The error codes this executor throws besides the runner's (ADR 0026 §2).
    public enum ErrorCode {
        public static let invalidURL = "invalid_url"
        public static let invalidHeader = "invalid_header"
        public static let credentialMisuse = "credential_misuse"
        public static let credentialUnknown = "credential_unknown"
        public static let timeout = "timeout"
        public static let responseTooLarge = "response_too_large"
        public static let tlsError = "tls_error"
        public static let connectionFailed = "connection_failed"
        public static let httpStatus = "http_status"
    }

    private static let logger = Logger(subsystem: "sereno.flowservices", category: "http-request")

    private let transport: any HTTPTransport
    private let secrets: any SecretStore
    private let onCredentialUsed: (@Sendable (String) async -> Void)?

    /// - Parameter onCredentialUsed: called with a credential's name (never its value) each time one resolves
    ///   for a request, so the app can stamp its "last used" time.
    public init(
        transport: any HTTPTransport,
        secrets: any SecretStore,
        onCredentialUsed: (@Sendable (String) async -> Void)? = nil
    ) {
        self.transport = transport
        self.secrets = secrets
        self.onCredentialUsed = onCredentialUsed
    }

    public func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let trusted = CredentialPlaceholder.trusted(in: input.context)
        let bound = Self.bindLiteralCredentials(input.action.config, trusted: trusted)
        let config = try Self.decode(bound.config)
        let rendered = try RenderedHTTPRequest(config, context: input.context)
        if let unknown = bound.unknown.min() {
            throw Self.unknownCredential(unknown)
        }
        let store: any SecretStore = onCredentialUsed.map { ReportingSecretStore(base: secrets, onRead: $0) } ?? secrets
        let request = try await rendered.urlRequest(resolvingWith: HTTPCredentialResolver(
            trusted: trusted,
            store: store
        ))
        let options = HTTPTransportOptions(
            timeout: input.action.timeoutSeconds,
            followRedirects: config.followRedirects,
            insecureTLS: config.insecureTLS
        )
        if config.insecureTLS {
            // ADR 0026 §2: logged at .notice. Slug and host only; never the path, query or headers.
            let slug = input.action.slug.rawValue
            let host = rendered.url.host ?? ""
            Self.logger.notice(
                "\(slug, privacy: .public) skips TLS certificate validation for \(host, privacy: .private)"
            )
        }
        let response: HTTPTransportResponse
        do {
            response = try await transport.perform(request, options: options)
        } catch let error as HTTPTransportError {
            throw Self.actionError(for: error, request: request)
        }
        if config.failOnStatus.contains(where: { $0.matches(response.status) }) {
            // The body is never quoted: it may echo request values (ADR 0019).
            throw ActionError(code: ErrorCode.httpStatus, message: "HTTP \(response.status)")
        }
        return ExecutionResult(output: HTTPResponseEvent.event(for: response))
    }

    // MARK: - Helpers

    static func unknownCredential(_ name: String) -> ActionError {
        ActionError(
            code: ErrorCode.credentialUnknown,
            message: "No credential is named \"\(name)\"; add it in Settings › Credentials."
        )
    }

    /// Binds each `$credential:<name>` the author typed into a config string value (not a key) to this run's
    /// placeholder for that name, before any template renders, so a literal in the config keeps resolving while
    /// the same text arriving from data during rendering stays literal (ADR 0023 §2, 2026-11-15 note). Names the
    /// run has no placeholder for are left as typed and returned in `unknown`.
    static func bindLiteralCredentials(
        _ config: [String: JSONValue],
        trusted: [String: String]
    ) -> (config: [String: JSONValue], unknown: [String]) {
        let byName = Dictionary(trusted.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        var unknown: [String] = []
        func bind(_ value: JSONValue) -> JSONValue {
            switch value {
            case let .string(text):
                .string(CredentialPlaceholderScanner.replacingNames(in: text) { name in
                    if byName[name] == nil, !unknown.contains(name) {
                        unknown.append(name)
                    }
                    return byName[name]
                })
            case let .array(elements):
                .array(elements.map(bind))
            case let .object(members):
                .object(members.mapValues(bind))
            case .null, .bool, .number:
                value
            }
        }
        return (config.mapValues(bind), unknown)
    }

    private static func decode(_ config: [String: JSONValue]) throws(ActionError) -> HTTPRequestConfig {
        if let decoded = HTTPRequestConfig(config: config) {
            return decoded
        }
        let issues = HTTPRequestConfig.issues(in: config).map { "\($0.field) \($0.message)" }
        throw ActionError(
            code: ActionError.RunnerCode.invalidConfig,
            message: "The HTTP Request config is invalid: " + issues.joined(separator: "; ")
        )
    }

    /// Maps a transport failure to its action error code (ADR 0026 §2). Transport details are kept for
    /// diagnosis, with the request URL cut back to scheme, host and path so a resolved query value can never
    /// ride along in the message.
    static func actionError(for error: HTTPTransportError, request: URLRequest) -> ActionError {
        switch error {
        case .timeout:
            ActionError(code: ErrorCode.timeout, message: "The request timed out.")
        case let .responseTooLarge(bytes):
            ActionError(
                code: ErrorCode.responseTooLarge,
                message: "The response body exceeded the cap (\(bytes) bytes or more; the limit is "
                    + "\(HTTPTransportOptions.defaultMaxResponseBytes / 1_048_576) MB)."
            )
        case let .tls(detail):
            ActionError(code: ErrorCode.tlsError, message: "TLS failed: " + redacted(detail, request: request))
        case let .connection(detail):
            ActionError(
                code: ErrorCode.connectionFailed,
                message: "The connection failed: " + redacted(detail, request: request)
            )
        }
    }

    private static func redacted(_ detail: String, request: URLRequest) -> String {
        guard let url = request.url, var bare = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return detail
        }
        bare.query = nil
        bare.fragment = nil
        bare.user = nil
        bare.password = nil
        var output = detail.replacingOccurrences(of: url.absoluteString, with: bare.string ?? "")
        if let query = url.query(percentEncoded: true), !query.isEmpty {
            output = output.replacingOccurrences(of: query, with: "…")
        }
        return output
    }
}

/// A `SecretStore` that reports the name of every secret it finds, after the lookup and never with the value.
struct ReportingSecretStore: SecretStore {
    let base: any SecretStore
    let onRead: @Sendable (String) async -> Void

    func secret(named name: String) async throws -> String? {
        let value = try await base.secret(named: name)
        if value != nil {
            await onRead(name)
        }
        return value
    }

    func setSecret(_ value: String, named name: String) async throws {
        try await base.setSecret(value, named: name)
    }

    func deleteSecret(named name: String) async throws {
        try await base.deleteSecret(named: name)
    }

    func names() async throws -> [String] {
        try await base.names()
    }
}
